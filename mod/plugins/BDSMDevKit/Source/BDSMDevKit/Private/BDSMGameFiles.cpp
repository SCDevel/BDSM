#include "BDSMGameFiles.h"

#include "Animation/BlendProfile.h"
#include "BDSMAssetList.h"
#include "Engine/SkeletalMeshSocket.h"
#include "HAL/FileManager.h"
#include "HAL/PlatformMisc.h"
#include "HAL/PlatformProcess.h"
#include "IO/IoDispatcher.h"
#include "IO/PackageId.h"
#include "Misc/FileHelper.h"
#include "Misc/Paths.h"
#include "PhysicsEngine/BodySetup.h"
#include "Serialization/BulkData.h"
#include "Serialization/ZenPackageHeader.h"
#include "UObject/LazyObjectPtr.h"
#include "UObject/Package.h"
#include "UObject/SoftObjectPtr.h"
#include "UObject/UObjectIterator.h"

#if PLATFORM_WINDOWS
#include "Windows/WindowsPlatformMisc.h"
#endif

namespace
{
	const TCHAR* GameFolder = TEXT("steamapps/common/Bodycam/Bodycam/Content/Paks");

	struct FGame
	{
		TArray<TUniquePtr<FIoStoreReader>> Containers;
		TMap<FPackageObjectIndex, UClass*> Classes; // as packages refer to them
		TSet<FString> Unreadable; // packages with which Unreal crashed
	};
	TUniquePtr<FGame> Game;
	FString OpenedFolder;

	TArray<FString> GetSteamFolders()
	{
#if PLATFORM_WINDOWS
		FString Folder;
		FWindowsPlatformMisc::QueryRegKey(HKEY_CURRENT_USER, TEXT("Software\\Valve\\Steam"), TEXT("SteamPath"), Folder);
		return { Folder };
#else
		// As in run-proton.sh.
		const FString Home = FPlatformProcess::UserHomeDir();
		return { Home / TEXT(".local/share/Steam"), Home / TEXT(".steam/steam") };
#endif
	}

	FIoBuffer ReadChunk(const FIoChunkId& Id, const FIoReadOptions& Part = FIoReadOptions())
	{
		for (const TUniquePtr<FIoStoreReader>& One : Game->Containers)
		{
			if (!One->GetChunkInfo(Id).IsOk()) continue;
			TIoStatusOr<FIoBuffer> Data = One->Read(Id, Part);
			return Data.IsOk() ? Data.ConsumeValueOrDie() : FIoBuffer();
		}
		return FIoBuffer();
	}

	/** Gives a finished package to Unreal's own code for loading, which has the version of the game. It does the same as FExportArchive in Unreal's AsyncLoading2.cpp. */
	class FPackageReader final : public FArchive
	{
	public:
		FPackageReader(const FZenPackageHeader& InHeader, const FIoBuffer& InData, FPackageId InId, BDSMGameFiles::FResolve InResolve, const BDSMGameFiles::FOptions& InOptions)
			: Header(InHeader), Data(InData), Id(InId), Resolve(InResolve), Options(InOptions)
		{
			SetUEVer(GPackageFileUEVersion);
			SetLicenseeUEVer(GPackageFileLicenseeUEVersion);
			SetUseUnversionedPropertySerialization(true);
			SetIsLoadingFromCookedPackage(true);
			SetIsLoading(true);
			SetIsPersistent(true);
			SetFilterEditorOnly(true);
		}

		void Select(const FExportMapEntry& Export)
		{
			Begin = At = Header.PackageSummary->HeaderSize + Export.CookedSerialOffset;
			End = Begin + Export.CookedSerialSize;
			if (End > int64(Data.DataSize())) SetError();
		}

		TArray<UObject*> Exports;

		using FArchive::operator<<;

		virtual void Serialize(void* To, int64 Length) override
		{
			if (Length <= 0) return;
			if (IsError() || At + Length > End)
			{
				SetError();
				FMemory::Memzero(To, Length);
				return;
			}
			FMemory::Memcpy(To, Data.Data() + At, Length);
			At += Length;
		}
		virtual int64 Tell() override { return At - Begin; }
		virtual void Seek(int64 To) override { At = Begin + To; }
		virtual int64 TotalSize() override { return End - Begin; }
		virtual FString GetArchiveName() const override { return Header.PackageName.ToString(); }
		virtual void UsingCustomVersion(const FGuid&) override {}
		virtual FArchive* GetCacheableArchive() override { return nullptr; }

		virtual FArchive& operator<<(FName& Name) override
		{
			uint32 Index = 0, Number = 0;
			*this << Index << Number;
			if (IsError() || !Header.NameMap.TryGetName(FMappedName::Create(Index, Number, FMappedName::EType::Package), Name))
			{
				SetError();
				Name = FName();
			}
			return *this;
		}

		virtual FArchive& operator<<(UObject*& Object) override
		{
			FPackageIndex Index;
			*this << Index;
			Object = nullptr;
			if (Index.IsExport()) Object = Exports.IsValidIndex(Index.ToExport()) ? Exports[Index.ToExport()] : nullptr;
			else if (Index.IsImport() && Header.ImportMap.IsValidIndex(Index.ToImport()))
			{
				const FPackageObjectIndex Import = Header.ImportMap[Index.ToImport()];
				if (Import.IsScriptImport()) Object = Game->Classes.FindRef(Import);
				else if (Import.IsPackageImport())
				{
					const int32 Package = Import.ToPackageImportRef().GetImportedPackageIndex();
					const FObjectPropertyBase* Property = CastField<FObjectPropertyBase>(GetSerializedProperty());
					if (Header.ImportedPackageNames.IsValidIndex(Package)) Object = Resolve(Header.ImportedPackageNames[Package].ToString(), Property ? Property->PropertyClass.Get() : UObject::StaticClass());
				}
			}
			return *this;
		}
		virtual FArchive& operator<<(FObjectPtr& Value) override
		{
			UObject* Object = nullptr;
			*this << Object;
			Value = Object;
			return *this;
		}
		virtual FArchive& operator<<(FWeakObjectPtr& Value) override
		{
			UObject* Object = nullptr;
			*this << Object;
			Value = Object;
			return *this;
		}
		virtual FArchive& operator<<(FLazyObjectPtr&) override
		{
			FUniqueObjectGuid Unused;
			*this << Unused;
			return *this;
		}
		virtual FArchive& operator<<(FSoftObjectPath& Value) override
		{
			Value.SerializePath(*this);
			return *this;
		}
		virtual FArchive& operator<<(FSoftObjectPtr& Value) override
		{
			FSoftObjectPath Path;
			*this << Path;
			Value = Path;
			return *this;
		}

		// Large data, such as the details of a mesh, is in chunks of its own.
		virtual bool SerializeBulkData(FBulkData& Bulk, const FBulkDataSerializationParams&) override
		{
			int32 Index = INDEX_NONE;
			*this << Index;
			if (!Header.BulkDataMap.IsValidIndex(Index))
			{
				SetError();
				return true;
			}
			const FBulkDataMapEntry& Entry = Header.BulkDataMap[Index];
			if (Entry.SerialSize <= 0) return true;
			const uint8* From = nullptr;
			FIoBuffer Chunk;
			if (!(Entry.Flags & BULKDATA_PayloadAtEndOfFile))
			{
				if (At + Entry.SerialSize <= End) From = Data.Data() + At;
				At += Entry.SerialSize;
			}
			else
			{
				const EIoChunkType Type = Entry.Flags & BULKDATA_OptionalPayload ? EIoChunkType::OptionalBulkData
					: Entry.Flags & BULKDATA_MemoryMappedPayload ? EIoChunkType::MemoryMappedBulkData : EIoChunkType::BulkData;
				const FIoChunkId Part = CreateBulkDataIoChunkId(Id.Value(), 0, Entry.CookedIndex.GetValue(), Type);
				if (Entry.SerialSize > Options.LargestBulk)
				{
					if (Options.LeftOut) Options.LeftOut->Add(&Bulk, { Part, Entry.SerialOffset, Entry.SerialSize });
					return true;
				}
				Chunk = ReadChunk(Part, FIoReadOptions(Entry.SerialOffset, Entry.SerialSize));
				if (int64(Chunk.DataSize()) == Entry.SerialSize) From = Chunk.Data();
			}
			if (!From)
			{
				SetError();
				return true;
			}
			Bulk.Lock(LOCK_READ_WRITE);
			FMemory::Memcpy(Bulk.Realloc(Entry.SerialSize, 1), From, Entry.SerialSize);
			Bulk.Unlock();
			return true;
		}

	private:
		const FZenPackageHeader& Header;
		const FIoBuffer& Data;
		FPackageId Id;
		BDSMGameFiles::FResolve Resolve;
		const BDSMGameFiles::FOptions& Options;
		int64 Begin = 0, At = 0, End = 0;
	};

	// Unreal stops at once if data is not what its code expects, for example after an update of the game. This file then
	// still names the package, which is left out from the next start on.
	struct FMark
	{
		explicit FMark(const FString& Path) : File(GetFile(TEXT("reading.txt"))), Before(Now)
		{
			Set(Path);
		}
		// One package can need another, such as a character its skeleton.
		~FMark() { Set(Before); }
		void Set(const FString& Path)
		{
			Now = Path;
			if (File.IsEmpty()) return;
			if (Path.IsEmpty()) IFileManager::Get().Delete(*File, false, false, true);
			else FFileHelper::SaveStringToFile(Path, *File);
		}
		static FString GetFile(const TCHAR* Name)
		{
			const FString Folder = FBDSMAssetList::GetFolder();
			return Folder.IsEmpty() ? FString() : Folder / Name;
		}
		FString File, Before;
		static inline FString Now;
	};

	void FindUnreadable()
	{
		const FString Mark = FMark::GetFile(TEXT("reading.txt")), List = FMark::GetFile(TEXT("unreadable.txt"));
		if (Mark.IsEmpty()) return;
		FString Path;
		if (FPaths::FileExists(Mark) && FFileHelper::LoadFileToString(Path, *Mark))
		{
			UE_LOG(LogTemp, Warning, TEXT("BDSM: Unreal closed while it read %s. It is left out from now on; see %s"), *Path, *List);
			FFileHelper::SaveStringToFile(Path + TEXT("\n"), *List, FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM, &IFileManager::Get(), FILEWRITE_Append);
			IFileManager::Get().Delete(*Mark);
		}
		TArray<FString> Lines;
		if (FPaths::FileExists(List)) FFileHelper::LoadFileToStringArray(Lines, *List);
		Game->Unreadable.Append(Lines);
	}
}

FString BDSMGameFiles::GetFolder()
{
	const FString Chosen = GetDefault<UBDSMSettings>()->BodycamFolder.Path;
	if (!Chosen.IsEmpty())
	{
		const FString Folder = Chosen / TEXT("Bodycam/Content/Paks");
		return FPaths::DirectoryExists(Folder) ? Folder : FString();
	}
	for (const FString& Steam : GetSteamFolders())
	{
		TArray<FString> Lines;
		const FString List = Steam / TEXT("steamapps/libraryfolders.vdf");
		if (Steam.IsEmpty() || !FPaths::FileExists(List) || !FFileHelper::LoadFileToStringArray(Lines, *List)) continue;
		for (const FString& Line : Lines)
		{
			// "path"		"/mnt/games/SteamLibrary"
			TArray<FString> Parts;
			Line.ParseIntoArray(Parts, TEXT("\""));
			Parts.RemoveAll([](const FString& Part) { return Part.TrimStartAndEnd().IsEmpty(); });
			if (Parts.Num() != 2 || Parts[0] != TEXT("path")) continue;
			const FString Folder = Parts[1].Replace(TEXT("\\\\"), TEXT("/")) / GameFolder;
			if (FPaths::DirectoryExists(Folder)) return Folder;
		}
	}
	return FString();
}

bool BDSMGameFiles::CanRead()
{
	if (!GetDefault<UBDSMSettings>()->bShowModels) return false;
	if (Game) return !Game->Containers.IsEmpty();
	Game = MakeUnique<FGame>();
	OpenedFolder = GetFolder();
	if (OpenedFolder.IsEmpty()) return false;
	const double Started = FPlatformTime::Seconds();
	TArray<FString> Names;
	IFileManager::Get().FindFiles(Names, *(OpenedFolder / TEXT("*.utoc")), true, false);
	for (const FString& Name : Names)
	{
		TUniquePtr<FIoStoreReader> Container = MakeUnique<FIoStoreReader>();
		if (Container->Initialize(FString(OpenedFolder / FPaths::GetBaseFilename(Name)), {}).IsOk()) Game->Containers.Add(MoveTemp(Container));
	}
	for (TObjectIterator<UClass> It; It; ++It)
	{
		if (It->HasAnyClassFlags(CLASS_Native)) Game->Classes.Add(FPackageObjectIndex::FromScriptPath(It->GetPathName()), *It);
	}
	FindUnreadable();
	UE_LOG(LogTemp, Display, TEXT("BDSM: %d of %d containers of the game opened in %.2f s"), Game->Containers.Num(), Names.Num(), FPlatformTime::Seconds() - Started);
	return !Game->Containers.IsEmpty();
}

UObject* BDSMGameFiles::Read(const FString& Path, const UClass* Class, FResolve Resolve, const FOptions& Options)
{
	if (!CanRead() || Game->Unreadable.Contains(Path)) return nullptr;
	const FPackageId Id = FPackageId::FromName(FName(Path));
	const FIoBuffer Data = ReadChunk(CreateIoChunkId(Id.Value(), 0, EIoChunkType::ExportBundleData));
	if (Data.DataSize() < sizeof(FZenPackageSummary)) return nullptr;
	const FMark Mark(Path);
	FString Problem;
	const FZenPackageHeader Header = FZenPackageHeader::MakeView(Data.GetView(), Problem);
	if (!Problem.IsEmpty()) return nullptr;

	static int32 Number = 0;
	UPackage* Package = CreatePackage(*FString::Printf(TEXT("/Temp/Bodycam/%d"), ++Number));
	Package->SetFlags(RF_Transient);
	// The last two are what the packages of a finished game have. Without them, Unreal would work out anew when to show the levels of detail, from data that is not there.
	Package->SetPackageFlags(PKG_InMemoryOnly | PKG_Cooked | PKG_FilterEditorOnly);
	// Unreal's name for finished content that it can show, but not change.
	Package->bIsCookedForEditor = true;

	FPackageReader Reader(Header, Data, Id, Resolve, Options);
	const auto Add = [&](const FExportMapEntry& Export, UObject* Outer)
	{
		return NewObject<UObject>(Outer, Game->Classes.FindRef(Export.ClassIndex), Header.NameMap.GetName(Export.ObjectName), RF_Transient);
	};
	const int32 MainIndex = Header.ExportMap.IndexOfByPredicate([&](const FExportMapEntry& Export)
	{
		const UClass* Own = Game->Classes.FindRef(Export.ClassIndex);
		return Own && Own->IsChildOf(Class) && !Own->HasAnyClassFlags(CLASS_Abstract);
	});
	UObject* Main = MainIndex == INDEX_NONE ? nullptr : Add(Header.ExportMap[MainIndex], Package);
	if (!Main) return nullptr;
	for (int32 Index = 0; Index < Header.ExportMap.Num(); ++Index)
	{
		// Other objects, such as those of plugins that this project doesn't have, are not needed. A shape for
		// collisions only counts inside of its mesh. A skeleton doesn't work with empty places in its lists.
		const UClass* Own = Game->Classes.FindRef(Header.ExportMap[Index].ClassIndex);
		const bool bPart = Own && !Options.bOnlyProperties && (Own->IsChildOf<UBodySetup>() || Own->IsChildOf<USkeletalMeshSocket>() || Own->IsChildOf<UBlendProfile>());
		Reader.Exports.Add(Index == MainIndex ? Main : bPart ? Add(Header.ExportMap[Index], Main) : nullptr);
	}
	for (int32 Index = 0; Index < Header.ExportMap.Num(); ++Index)
	{
		UObject* Object = Reader.Exports[Index];
		if (!Object) continue;
		Reader.Select(Header.ExportMap[Index]);
		if (Options.bOnlyProperties) Object->UObject::Serialize(Reader);
		else Object->Serialize(Reader);
		if (Object == Main && Options.After) Options.After(Object, Reader);
	}
	return Reader.IsError() ? nullptr : Main;
}

// Only what is known without its objects. Returns false if there is no such package.
static bool ReadHeader(const FString& Path, TFunctionRef<void(const FZenPackageHeader&)> Use)
{
	if (!BDSMGameFiles::CanRead()) return false;
	const FIoBuffer Data = ReadChunk(CreateIoChunkId(FPackageId::FromName(FName(Path)).Value(), 0, EIoChunkType::ExportBundleData));
	if (Data.DataSize() < sizeof(FZenPackageSummary)) return false;
	FString Problem;
	const FZenPackageHeader Header = FZenPackageHeader::MakeView(Data.GetView(), Problem);
	if (!Problem.IsEmpty()) return false;
	Use(Header);
	return true;
}

const UClass* BDSMGameFiles::GetClass(const FString& Path)
{
	const UClass* Class = nullptr;
	// Its name is that of the package.
	const FName Name(*FPaths::GetCleanFilename(Path));
	ReadHeader(Path, [&](const FZenPackageHeader& Header)
	{
		for (const FExportMapEntry& Export : Header.ExportMap)
			if (!Class && Header.NameMap.GetName(Export.ObjectName) == Name) Class = Game->Classes.FindRef(Export.ClassIndex);
	});
	return Class;
}

TArray<FString> BDSMGameFiles::GetUsed(const FString& Path)
{
	TArray<FString> Used;
	ReadHeader(Path, [&](const FZenPackageHeader& Header) { for (const FName& Name : Header.ImportedPackageNames) Used.Add(Name.ToString()); });
	return Used;
}

FIoBuffer BDSMGameFiles::ReadPiece(const FPart& Part, int64 Offset, int64 Size)
{
	if (!CanRead() || Offset < 0 || Size <= 0 || Offset + Size > Part.Size) return FIoBuffer();
	FIoBuffer Data = ReadChunk(Part.Chunk, FIoReadOptions(Part.Offset + Offset, Size));
	return int64(Data.DataSize()) == Size ? Data : FIoBuffer();
}

void BDSMGameFiles::Close() { Game.Reset(); }

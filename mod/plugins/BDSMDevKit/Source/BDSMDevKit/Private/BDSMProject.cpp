#include "BDSMProject.h"

#include "BDSMAssetList.h"
#include "Editor.h"
#include "Engine/World.h"
#include "HAL/FileManager.h"
#include "Misc/FileHelper.h"
#include "Misc/Paths.h"
#include "Misc/PackageName.h"
#include "UObject/Package.h"

static TUniquePtr<FArchive> Running;
static FDelegateHandle Changing;
static TMap<FName, FDateTime> Changes; // when each package was changed last, since Unreal started

FString BDSMProject::GetFolder()
{
	const FString Folder = FPaths::ConvertRelativePathToFull(FPaths::ProjectDir());
	return FPaths::FileExists(Folder / TEXT("mod.toml")) ? Folder : FString();
}

FString BDSMProject::GetId()
{
	const FString Folder = GetFolder();
	return Folder.IsEmpty() ? FString() : FPaths::GetCleanFilename(FPaths::GetPath(Folder / TEXT("x")));
}

FString BDSMProject::ReadValue(const FString& File, const FString& Key)
{
	TArray<FString> Lines;
	FFileHelper::LoadFileToStringArray(Lines, *File);
	for (const FString& Line : Lines)
	{
		FString Name, Rest;
		if (Line.TrimStart().StartsWith(TEXT("["))) break;
		if (!Line.Split(TEXT("="), &Name, &Rest) || Name.TrimStartAndEnd() != Key) continue;
		Rest.TrimStartInline();
		const TCHAR Quote = Rest.IsEmpty() ? 0 : Rest[0];
		if (Quote != '"' && Quote != '\'') break;
		FString Value;
		for (int32 Index = 1; Index < Rest.Len() && Rest[Index] != Quote; ++Index)
		{
			// Only "..." has escapes.
			if (Quote == '"' && Rest[Index] == '\\' && Index + 1 < Rest.Len()) ++Index;
			Value += Rest[Index];
		}
		return Value;
	}
	return FString();
}

// BDSM deletes this file when the mod is installed, or writes "failed: " and the reason into it; see src/projects.rs there.
static FString GetRequest() { return BDSMProject::GetFolder() / TEXT(".install"); }

FString BDSMProject::AskToInstall()
{
	const FString Folder = GetFolder(), BDSM = UBDSMSettings::GetBDSMFolder();
	if (Folder.IsEmpty()) return TEXT("This is not a project from BDSM. Make one on the DEVKIT page of the game");
	if (BDSM.IsEmpty() || !FPaths::IsSamePath(FPaths::GetPath(FPaths::GetPath(Folder / TEXT("x"))), BDSM / TEXT("projects")))
		return TEXT("The project is not in the folder \"projects\" of BDSM");
	if (!FFileHelper::SaveStringToFile(TEXT(""), *GetRequest())) return TEXT("The project's folder can't be written to");
	// The mod BDSM DevKit looks for this one while the game runs. Without it, the next start of BDSM finds the other.
	FFileHelper::SaveStringToFile(GetId(), *(FBDSMAssetList::GetFolder() / TEXT("install.txt")), FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM);
	return FString();
}

BDSMProject::EInstall BDSMProject::GetInstall(FString& Problem)
{
	if (!FPaths::FileExists(GetRequest())) return EInstall::Done;
	FString Text;
	FFileHelper::LoadFileToString(Text, *GetRequest());
	if (!Text.Split(TEXT("failed: "), nullptr, &Problem)) return EInstall::Waiting;
	IFileManager::Get().Delete(*GetRequest());
	return EInstall::Failed;
}

// BDSM writes the first file when it has installed the mod. The other one is there until then.
static FDateTime GetInstallTime()
{
	const FString Folder = BDSMProject::GetFolder();
	if (Folder.IsEmpty()) return FDateTime::MinValue();
	IFileManager& Files = IFileManager::Get();
	return FMath::Max(Files.GetTimeStamp(*(Folder / TEXT(".installed"))), Files.GetTimeStamp(*GetRequest()));
}

bool BDSMProject::WasInstalled() { return GetInstallTime() != FDateTime::MinValue(); }

bool BDSMProject::HasChanged()
{
	const UWorld* World = GEditor ? GEditor->GetEditorWorldContext().World() : nullptr;
	if (!World) return false;
	const FName Level = World->GetPackage()->GetFName();
	// Saving a level after the export changes its file, but not the map.
	if (const FDateTime* Time = Changes.Find(Level)) return *Time > GetInstallTime();
	FString File;
	return FPackageName::DoesPackageExist(Level.ToString(), &File) && IFileManager::Get().GetTimeStamp(*File) > GetInstallTime();
}

void BDSMProject::Start()
{
	Changing = UPackage::PackageMarkedDirtyEvent.AddLambda([](UPackage* Package, bool) { Changes.Add(Package->GetFName(), FDateTime::UtcNow()); });
	// BDSM sees that this can't be opened for writing; see run-proton.sh and src/unreal.rs there.
	if (!IsRunningCommandlet()) Running.Reset(IFileManager::Get().CreateFileWriter(*(FPaths::ProjectSavedDir() / TEXT("running")), FILEWRITE_Silent));
}

void BDSMProject::Stop()
{
	UPackage::PackageMarkedDirtyEvent.Remove(Changing);
	Running.Reset();
}

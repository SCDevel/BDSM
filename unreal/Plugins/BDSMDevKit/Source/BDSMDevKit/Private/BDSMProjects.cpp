#include "BDSMProjects.h"

#include "BDSMActors.h"
#include "BDSMAssetList.h"
#include "BDSMGameContent.h"
#include "BDSMMenu.h"
#include "Containers/Ticker.h"
#include "Editor.h"
#include "EngineUtils.h"
#include "FileHelpers.h"
#include "Framework/Application/SlateApplication.h"
#include "HAL/FileManager.h"
#include "Misc/FileHelper.h"
#include "Misc/PackageName.h"
#include "Misc/Paths.h"

/** A level of this project, which new ones are copies of. */
static const TCHAR* Template = TEXT("/Game/Template/Template");

static TUniquePtr<FArchive> Running;
static FTSTicker::FDelegateHandle Ticker;

/** A folder of the user, because BDSM and this project can be anywhere. BDSM has the same in run-proton.sh and src/unreal.rs. */
static FString GetLink() { return FString(FPlatformProcess::UserSettingsDir()) / TEXT("BDSMDevKit"); }

static bool Write(const FString& File, const FString& Text)
{
	return FFileHelper::SaveStringToFile(Text, *File, FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM);
}

/** The text of a key at the start of a TOML file, before its first table. */
static FString ReadValue(const FString& File, const FString& Key)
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

static bool IsId(const FString& Id)
{
	for (const TCHAR Letter : Id) if (!(Letter >= 'a' && Letter <= 'z') && !(Letter >= '0' && Letter <= '9') && Letter != '-' && Letter != '_') return false;
	return !Id.IsEmpty();
}

static bool MakeLevel(const FString& Level, const FString& Id, const FString& Title)
{
	UWorld* World = UEditorLoadingAndSavingUtils::NewMapFromTemplate(Template, false);
	if (!World) return false;
	for (ABDSMMapSettings* Settings : TActorRange<ABDSMMapSettings>(World))
	{
		Settings->Id = Id;
		if (!Title.IsEmpty()) Settings->Title = Title;
	}
	return UEditorLoadingAndSavingUtils::SaveMap(World, Level);
}

bool BDSMProjects::Open(const FString& Folder, const FString& Id, FString& Problem)
{
	const FString Project = Folder / TEXT("projects") / Id;
	auto Fail = [&Problem](const FString& Text) { Problem = Text; return false; };
	if (!IsId(Id) || !FPaths::FileExists(Project / TEXT("mod.toml"))) return Fail(FString::Printf(TEXT("There is no project '%s' in %s"), *Id, *Folder));
	FString Level = ReadValue(Project / TEXT("devkit.toml"), TEXT("level"));
	if (Level.IsEmpty()) Level = FString::Printf(TEXT("/Game/Mods/%s/Map"), *Id);
	if (!Level.StartsWith(TEXT("/Game/")) || !FPackageName::IsValidLongPackageName(Level)) return Fail(FString::Printf(TEXT("'%s' in devkit.toml is not a level"), *Level));
	const UWorld* World = GEditor->GetEditorWorldContext().World();
	if (World && World->GetOutermost()->GetName() == Level) return true;

	const bool bExists = FPackageName::DoesPackageExist(Level);
	// Its author has moved or deleted it, so an empty one would be a surprise.
	if (!bExists && FPaths::FileExists(Project / TEXT("map/map.json")))
		return Fail(FString::Printf(TEXT("The level %s does not exist. If you moved it, change 'level' in devkit.toml of the project"), *Level));
	if (!IsRunningCommandlet() && !FEditorFileUtils::SaveDirtyPackages(true, true, true)) return Fail(TEXT("The project was not opened"));
	if (bExists ? !UEditorLoadingAndSavingUtils::LoadMap(Level) : !MakeLevel(Level, Id, ReadValue(Project / TEXT("mod.toml"), TEXT("name"))))
		return Fail(FString::Printf(TEXT("The level %s can't be opened"), *Level));
	return true;
}

bool BDSMProjects::Describe(const FString& Project, const FString& Level)
{
	const FString File = Project / TEXT("devkit.toml");
	return FPaths::FileExists(File) || Write(File, FString::Printf(TEXT("# For BDSM DevKit. Not part of the mod.\nkind = \"unreal\"\nlevel = \"%s\"\n"), *Level));
}

/** The folder from BDSM is right, whatever was chosen in the settings before. */
static void SetFolder(const FString& Folder)
{
	UBDSMSettings* Settings = GetMutableDefault<UBDSMSettings>();
	if (FPaths::IsSamePath(UBDSMSettings::GetBDSMFolder(), Folder)) return;
	Settings->BDSMFolder.Path = Folder;
	Settings->SaveConfig();
	FBDSMGameContent::Refresh();
}

static bool Look(float)
{
	const FString File = GetLink() / TEXT("open.txt");
	IFileManager& Files = IFileManager::Get();
	if (!Files.FileExists(*File)) return true;
	// Later, when nothing else is going on.
	if (GEditor->PlayWorld || GIsSlowTask || FSlateApplication::Get().GetActiveModalWindow()) return true;
	TArray<FString> Lines;
	FFileHelper::LoadFileToStringArray(Lines, *File);
	const FTimespan Age = FDateTime::UtcNow() - Files.GetTimeStamp(*File);
	Files.Delete(*File);
	// One that was left behind is no longer expected.
	if (Lines.Num() < 2 || Age > FTimespan::FromMinutes(30)) return true;
	const FString Folder = FPaths::ConvertRelativePathToFull(Lines[1]);
	if (!FPaths::DirectoryExists(Folder / TEXT("projects"))) return true;
	SetFolder(Folder);
	if (const TSharedPtr<SWindow> Window = FSlateApplication::Get().GetActiveTopLevelWindow()) Window->BringToFront(true);
	FString Problem;
	const bool bGood = BDSMProjects::Open(Folder, Lines[0], Problem);
	UE_LOG(LogTemp, Display, TEXT("BDSM DevKit: %s"), bGood ? *(Lines[0] + TEXT(" is open")) : *Problem);
	BDSMMenu::Notify(FText::FromString(bGood ? Lines[0] + TEXT(" is open. Export it with BDSM > Export Map.") : Problem), bGood);
	return true;
}

void BDSMProjects::Start()
{
	const FString Program = FPaths::ConvertRelativePathToFull(FPaths::EngineDir()) / TEXT("Binaries") / FPlatformProcess::GetBinariesSubdirectory()
		/ (PLATFORM_WINDOWS ? TEXT("UnrealEditor.exe") : TEXT("UnrealEditor"));
	Write(GetLink() / TEXT("places.txt"), Program + TEXT("\n") + FPaths::ConvertRelativePathToFull(FPaths::GetProjectFilePath()) + TEXT("\n"));
	if (IsRunningCommandlet()) return;
	// BDSM sees that it can't be opened for writing.
	Running.Reset(IFileManager::Get().CreateFileWriter(*(GetLink() / TEXT("running")), FILEWRITE_Silent));
	Ticker = FTSTicker::GetCoreTicker().AddTicker(FTickerDelegate::CreateStatic(&Look), 0.5f);
}

void BDSMProjects::Stop()
{
	FTSTicker::GetCoreTicker().RemoveTicker(Ticker);
	Running.Reset();
}

#include "BDSMProject.h"

#include "BDSMAssetList.h"
#include "HAL/FileManager.h"
#include "Misc/FileHelper.h"
#include "Misc/Paths.h"

static TUniquePtr<FArchive> Running;

FString BDSMProject::GetFolder()
{
	const FString Folder = FPaths::ConvertRelativePathToFull(FPaths::ProjectDir());
	return FPaths::FileExists(Folder / TEXT("mod.toml")) ? Folder : FString();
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
	FFileHelper::SaveStringToFile(FPaths::GetCleanFilename(FPaths::GetPath(Folder / TEXT("x"))), *(FBDSMAssetList::GetFolder() / TEXT("install.txt")), FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM);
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

void BDSMProject::Start()
{
	// BDSM sees that this can't be opened for writing; see run-proton.sh and src/unreal.rs there.
	if (!IsRunningCommandlet()) Running.Reset(IFileManager::Get().CreateFileWriter(*(FPaths::ProjectSavedDir() / TEXT("running")), FILEWRITE_Silent));
}

void BDSMProject::Stop() { Running.Reset(); }

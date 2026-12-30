#include "BDSMProject.h"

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

void BDSMProject::Start()
{
	// BDSM sees that this can't be opened for writing; see run-proton.sh and src/unreal.rs there.
	if (!IsRunningCommandlet()) Running.Reset(IFileManager::Get().CreateFileWriter(*(FPaths::ProjectSavedDir() / TEXT("running")), FILEWRITE_Silent));
}

void BDSMProject::Stop() { Running.Reset(); }

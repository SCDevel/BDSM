#include "BDSMAssetList.h"

#include "HAL/FileManager.h"
#include "Misc/FileHelper.h"
#include "Misc/Paths.h"

FString FBDSMAssetList::GetFile()
{
	const FString& Folder = GetDefault<UBDSMSettings>()->BDSMFolder.Path;
	return Folder.IsEmpty() ? FString() : Folder / TEXT("data/assets.txt");
}

const FBDSMAssetList& FBDSMAssetList::Get()
{
	static FBDSMAssetList List;
	const FString File = GetFile();
	const FDateTime Time = File.IsEmpty() ? FDateTime() : IFileManager::Get().GetTimeStamp(*File);
	if (File != List.FromFile || Time != List.FromTime)
	{
		List = FBDSMAssetList();
		List.FromFile = File;
		List.FromTime = Time;
		if (!File.IsEmpty() && FPaths::FileExists(File)) List.Read(File);
	}
	return List;
}

const FBDSMGameMesh* FBDSMAssetList::FindMesh(const FString& Path) const
{
	const TSharedPtr<FBDSMGameMesh>* Found = ByPath.Find(Path);
	return Found ? Found->Get() : nullptr;
}

static bool ReadVector(const FString& Text, FVector& Result)
{
	TArray<FString> Parts;
	if (Text.ParseIntoArrayWS(Parts) != 3) return false;
	Result = FVector(FCString::Atod(*Parts[0]), FCString::Atod(*Parts[1]), FCString::Atod(*Parts[2]));
	return !Result.ContainsNaN();
}

void FBDSMAssetList::Read(const FString& File)
{
	TArray<FString> Lines;
	if (!FFileHelper::LoadFileToStringArray(Lines, *File) || Lines.IsEmpty() || Lines[0] != TEXT("BDSM assets 1")) return;
	for (const FString& Line : Lines)
	{
		TArray<FString> Parts;
		Line.ParseIntoArray(Parts, TEXT("\t"), false);
		if (Parts.Num() == 2 && Parts[0] == TEXT("material"))
		{
			Materials.Add(Parts[1]);
			MaterialSet.Add(Parts[1]);
		}
		else if (Parts.Num() == 6 && Parts[0] == TEXT("mesh"))
		{
			TSharedPtr<FBDSMGameMesh> Mesh = MakeShared<FBDSMGameMesh>();
			Mesh->Path = Parts[1];
			if (!ReadVector(Parts[2], Mesh->Middle) || !ReadVector(Parts[3], Mesh->Size)) continue;
			Mesh->Triangles = FCString::Atoi(*Parts[4]);
			Mesh->bSolid = Parts[5] == TEXT("solid");
			Meshes.Add(Mesh);
			ByPath.Add(Mesh->Path, Mesh);
		}
	}
}

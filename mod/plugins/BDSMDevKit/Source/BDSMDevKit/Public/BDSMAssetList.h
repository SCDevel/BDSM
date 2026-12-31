#pragma once

#include "CoreMinimal.h"
#include "Engine/DeveloperSettings.h"
#include "BDSMAssetList.generated.h"

/** Project Settings > Plugins > BDSM DevKit. Kept for each user, not in the project. */
UCLASS(Config = EditorPerProjectUserSettings, meta = (DisplayName = "BDSM DevKit"))
class BDSMDEVKIT_API UBDSMSettings : public UDeveloperSettings
{
	GENERATED_BODY()

public:
	virtual FName GetCategoryName() const override { return TEXT("Plugins"); }

	/** The folder with BDSM.exe, for the list of the game's assets. Only needed if this project is not in its folder projects. */
	UPROPERTY(Config, EditAnywhere, BlueprintReadOnly, Category = "BDSM")
	FDirectoryPath BDSMFolder;

	/** Shows the real models and textures of Bodycam's assets in the level, and plays its sounds in the Content Browser. Unreal reads them from the installed game, and saves nothing of them. Applies after a restart of Unreal. */
	UPROPERTY(Config, EditAnywhere, BlueprintReadOnly, Category = "BDSM", meta = (DisplayName = "Show Models of the Game"))
	bool bShowModels = true;

	/** The folder of Bodycam, with Bodycam.exe. Only needed if it is not found through Steam. */
	UPROPERTY(Config, EditAnywhere, BlueprintReadOnly, Category = "BDSM")
	FDirectoryPath BodycamFolder;

	/** The folder that this project is in, or else the chosen one, which can be empty. */
	static FString GetBDSMFolder();
};

/** One of the game's own meshes. */
USTRUCT(BlueprintType)
struct FBDSMMeshInfo
{
	GENERATED_BODY()

	UPROPERTY(BlueprintReadOnly, Category = "BDSM")
	FString Path;

	/** The middle of its box, seen from its own centre. */
	UPROPERTY(BlueprintReadOnly, Category = "BDSM")
	FVector Middle = FVector::ZeroVector;

	UPROPERTY(BlueprintReadOnly, Category = "BDSM")
	FVector Size = FVector::ZeroVector;

	UPROPERTY(BlueprintReadOnly, Category = "BDSM")
	int32 Triangles = 0;

	/** Whether it has a collision. */
	UPROPERTY(BlueprintReadOnly, Category = "BDSM")
	bool bSolid = false;
};

/** One of the game's own sounds. */
struct FBDSMSoundInfo
{
	FString Path;
	float Seconds = 0;
	bool bLoops = false; // never ends by itself
};

/** What the DEVKIT page in the game wrote: names and sizes. */
class BDSMDEVKIT_API FBDSMAssetList
{
public:
	/** Reads the file again if it changed. */
	static const FBDSMAssetList& Get();

	/** What the game and the editor share: data/devkit in the BDSM folder; "" if that isn't known. */
	static FString GetFolder();
	static FString GetFile();

	const FBDSMMeshInfo* FindMesh(const FString& Path) const;
	bool HasSound(const FString& Path) const { return Sounds.ContainsByPredicate([&Path](const FBDSMSoundInfo& One) { return One.Path == Path; }); }
	bool HasMaterial(const FString& Path) const { return MaterialSet.Contains(Path); }
	/** The skeleton of a character or animation, or empty if the list doesn't have it. */
	FString GetSkeleton(const FString& Path) const { return Skeletons.FindRef(Path); }
	bool IsEmpty() const { return Meshes.IsEmpty(); }
	FDateTime GetTime() const { return FromTime; }

	TArray<TSharedPtr<FBDSMMeshInfo>> Meshes;
	TArray<FString> Materials;
	/** Characters and other animated meshes, and the animations. Lists from an older DevKit don't have them. */
	TArray<FString> Characters, Animations;
	/** Lists from an older DevKit don't have them either. */
	TArray<FBDSMSoundInfo> Sounds;

private:
	void Read(const FString& File);

	TMap<FString, TSharedPtr<FBDSMMeshInfo>> ByPath;
	TSet<FString> MaterialSet;
	TMap<FString, FString> Skeletons;
	FString FromFile;
	FDateTime FromTime;
};

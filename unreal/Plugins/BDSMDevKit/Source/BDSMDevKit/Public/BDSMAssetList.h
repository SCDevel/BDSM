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

	/** The folder with BDSM.exe. Not needed if this project is in a folder next to it. The asset list is read from there, and maps are exported to its mods folder. */
	UPROPERTY(Config, EditAnywhere, BlueprintReadOnly, Category = "BDSM")
	FDirectoryPath BDSMFolder;

	/** The chosen folder, or the one above this project if BDSM is there; "" if neither. */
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
	bool HasMaterial(const FString& Path) const { return MaterialSet.Contains(Path); }
	bool IsEmpty() const { return Meshes.IsEmpty(); }
	FDateTime GetTime() const { return FromTime; }

	TArray<TSharedPtr<FBDSMMeshInfo>> Meshes;
	TArray<FString> Materials;

private:
	void Read(const FString& File);

	TMap<FString, TSharedPtr<FBDSMMeshInfo>> ByPath;
	TSet<FString> MaterialSet;
	FString FromFile;
	FDateTime FromTime;
};

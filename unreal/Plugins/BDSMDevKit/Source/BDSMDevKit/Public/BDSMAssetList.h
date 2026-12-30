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

	/** The folder with BDSM.exe. The asset list is read from there, and maps are exported to its mods folder. */
	UPROPERTY(Config, EditAnywhere, BlueprintReadOnly, Category = "BDSM")
	FDirectoryPath BDSMFolder;
};

/** One of the game's own meshes. */
USTRUCT(BlueprintType)
struct FBDSMGameMesh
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

/** What `bdsm assets` wrote in the game: names and sizes. */
class BDSMDEVKIT_API FBDSMAssetList
{
public:
	/** Reads the file again if it changed. */
	static const FBDSMAssetList& Get();

	/** Where the list should be; "" if the BDSM folder isn't set. */
	static FString GetFile();

	const FBDSMGameMesh* FindMesh(const FString& Path) const;
	bool HasMaterial(const FString& Path) const { return MaterialSet.Contains(Path); }
	bool IsEmpty() const { return Meshes.IsEmpty(); }

	TArray<TSharedPtr<FBDSMGameMesh>> Meshes;
	TArray<FString> Materials;

private:
	void Read(const FString& File);

	TMap<FString, TSharedPtr<FBDSMGameMesh>> ByPath;
	TSet<FString> MaterialSet;
	FString FromFile;
	FDateTime FromTime;
};

#pragma once

#include "CoreMinimal.h"
#include "BDSMAssetList.h"
#include "Kismet/BlueprintFunctionLibrary.h"
#include "BDSMMapLibrary.generated.h"

class ABDSMGameAsset;

/** Something that the check found. */
USTRUCT(BlueprintType)
struct FBDSMProblem
{
	GENERATED_BODY()

	/** An error stops the export. Everything else is a warning. */
	UPROPERTY(BlueprintReadOnly, Category = "BDSM")
	bool bError = false;

	UPROPERTY(BlueprintReadOnly, Category = "BDSM")
	FString Text;

	/** What it is about, or empty. */
	UPROPERTY(BlueprintReadOnly, Category = "BDSM")
	TObjectPtr<AActor> Actor;
};

/** For Editor Utility Blueprints and Python. Each works with the level that is open in the editor. */
UCLASS()
class BDSMDEVKIT_API UBDSMMapLibrary : public UBlueprintFunctionLibrary
{
	GENERATED_BODY()

public:
	/** Looks for what wouldn't work in the game. */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static TArray<FBDSMProblem> CheckMap();

	/**
	 * Checks the map and writes it into a mod's folder. A new mod gets a manifest and a script; existing ones stay as they are.
	 * @param ModFolder  empty: the folder with the map's id in the BDSM folder's mods
	 */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static bool ExportMap(const FString& ModFolder, TArray<FBDSMProblem>& Problems);

	/** Where ExportMap writes to without a folder, or empty if the BDSM folder isn't set. */
	UFUNCTION(BlueprintPure, Category = "BDSM")
	static FString GetDefaultModFolder();

	/** The game's meshes whose path has all of these words. */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static TArray<FBDSMMeshInfo> FindGameMeshes(const FString& Words, int32 Limit = 100);

	/** Adds one of the game's meshes to the level. */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static ABDSMGameAsset* PlaceGameAsset(const FString& Path, const FTransform& Transform);
};

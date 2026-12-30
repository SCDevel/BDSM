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
	 * Checks the map and writes it into the folder of a project or mod. A new one gets a manifest and a script; existing ones stay as they are.
	 * @param ModFolder  empty: the project with the map's id in the BDSM folder
	 */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static bool ExportMap(const FString& ModFolder, TArray<FBDSMProblem>& Problems);

	/** Where ExportMap writes to without a folder, or empty if the BDSM folder isn't set. */
	UFUNCTION(BlueprintPure, Category = "BDSM")
	static FString GetDefaultModFolder();

	/** Opens the level of a project in the BDSM folder. The first time, it is made of a template. */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static bool OpenProject(const FString& Id, FString& Problem);

	/** The game's meshes whose path has all of these words. */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static TArray<FBDSMMeshInfo> FindGameMeshes(const FString& Words, int32 Limit = 100);

	/** Adds one of the game's meshes to the level. */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static ABDSMGameAsset* PlaceGameAsset(const FString& Path, const FTransform& Transform);
};

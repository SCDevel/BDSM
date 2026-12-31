#pragma once

#include "CoreMinimal.h"
#include "BDSMAssetList.h"
#include "Kismet/BlueprintFunctionLibrary.h"
#include "BDSMMapLibrary.generated.h"

class ABDSMGameAsset;

/** Something that the check found. */
class UEdGraphNode;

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

	/** The node of the Level Blueprint that it is about, or empty. */
	UPROPERTY()
	TObjectPtr<const UEdGraphNode> Node;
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
	 * @param ModFolder  empty: this Unreal project, if BDSM made it
	 */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static bool ExportMap(const FString& ModFolder, TArray<FBDSMProblem>& Problems);

	/** Where ExportMap writes to without a folder, or empty if BDSM didn't make this Unreal project. */
	UFUNCTION(BlueprintPure, Category = "BDSM")
	static FString GetDefaultModFolder();

	/** Starts Bodycam and hosts the installed version of this project's map. Returns why that is not possible, or an empty text. */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static FText LaunchMap();

	/** Shows in the editor's 3D views where players are blocked, or the level as usual again. */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static void ShowCollision(bool bShow);

	UFUNCTION(BlueprintPure, Category = "BDSM")
	static bool IsCollisionShown();

	/** The game's meshes whose path has all of these words. */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static TArray<FBDSMMeshInfo> FindGameMeshes(const FString& Words, int32 Limit = 100);

	/** The paths of all animations of the game. */
	UFUNCTION(BlueprintPure, Category = "BDSM")
	static TArray<FString> GetGameAnimations();

	/** What the nodes for sounds can play: the WAV files in the project's folder Sounds, then the game's own sounds. */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static TArray<FString> GetSounds();

	/** Plays one of the game's sounds in Unreal, once, or stops it if the path is empty. */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static bool ListenToGameSound(const FString& Path);

	/** Adds one of the game's meshes to the level. */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	static ABDSMGameAsset* PlaceGameAsset(const FString& Path, const FTransform& Transform);
};

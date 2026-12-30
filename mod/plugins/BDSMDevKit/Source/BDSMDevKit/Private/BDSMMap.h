#pragma once

#include "CoreMinimal.h"
#include "BDSMSequence.h"

class AActor;
class ABDSMBox;
class ABDSMButton;
class ABDSMText;
class ABDSMCharacter;
class ABDSMGameAsset;
class ABDSMMapSettings;
class ABDSMZombieZone;
class ULightComponentBase;
class UPrimitiveComponent;
struct FBDSMProblem;

/** One mesh of the map in map.glb. */
struct FBDSMPiece
{
	UPrimitiveComponent* Component = nullptr;
	FString Name;
	FTransform Transform;
	int64 Triangles = 0;
	bool bSolid = true;
	FString Gate;
};

/** The gate that an actor belongs to, or empty. */
FString BDSMGateOf(const AActor* Actor);

/** Whether it can be hidden, shown and moved in the game: a mesh, a light, or one of the game's own assets or characters. */
bool BDSMCanMove(const AActor* Actor);

/** Whether a text is the path of something that the game has. */
bool BDSMIsGamePath(const FString& Path);

/** What a level has that is exported. */
class FBDSMMap
{
public:
	explicit FBDSMMap(UWorld* World);

	/** Finds what wouldn't work in the game. */
	void Check(TArray<FBDSMProblem>& Problems) const;

	bool WriteJson(const FString& File) const;

	/** Writes the pieces with their materials. Nothing is written for a map of game assets only. */
	bool WriteModel(const FString& File, TArray<FBDSMProblem>& Problems) const;

	ABDSMMapSettings* Settings = nullptr;

private:
	struct FZone
	{
		ABDSMZombieZone* Actor;
		TArray<AActor*> Spawns;
	};

	/** The gate that an actor belongs to; its own name if a node of the Level Blueprint or a Level Sequence uses it; or what it is attached to, if that moves. */
	FString GroupOf(const AActor* Actor) const;
	/** The nearest actor above this one that moves, or nullptr. */
	const AActor* GetCarrier(const AActor* Actor) const;
	/** Its group as the map writes it, because the game sees capital letters. */
	const FString* GateOf(const AActor* Actor) const;
	void AddActor(AActor* Actor);
	bool AddComponent(UPrimitiveComponent* Component);
	void AddPiece(UPrimitiveComponent* Component, const FTransform& Transform, int64 Triangles, bool bVisible, bool bSolid);
	void CheckSight(TArray<FBDSMProblem>& Problems) const;

	/** The materials of the pieces that the game replaces with its own, by their name. */
	TMap<FString, FString> GetGameMaterials(TArray<FBDSMProblem>* Problems = nullptr) const;

	UWorld* World;
	TArray<ABDSMMapSettings*> AllSettings;
	TArray<FBDSMPiece> Pieces;
	TArray<AActor*> Starts, Markers, Doors, Boxes;
	TArray<ABDSMButton*> Buttons;
	TArray<ABDSMText*> Texts;
	TArray<ABDSMBox*> Walkable, Triggers;
	TArray<FZone> Zones;
	TArray<AActor*> Homeless; // zombie spawns outside of all zones
	TArray<ABDSMGameAsset*> Assets;
	TArray<ABDSMCharacter*> Characters;
	TArray<ULightComponentBase*> Lights;
	TArray<FBDSMSequence> Sequences;
	TArray<TPair<AActor*, FString>> LeftOut; // what isn't exported, and why
	TSet<FString> Names;
	TSet<const AActor*> Objects; // that the Level Blueprint hides, shows or moves, or a Level Sequence moves
	TMap<FString, const AActor*> Pivots; // the groups that can move, and the actor whose centre they turn around
	TMap<FString, TArray<FString>> Gates; // the pieces of each, and of each object
};

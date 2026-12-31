#pragma once

#include "CoreMinimal.h"
#include "GameFramework/Actor.h"
#include "BDSMActors.generated.h"

class UAnimSequence;
class UArrowComponent;
class UBoxComponent;
class UCapsuleComponent;
class UInstancedStaticMeshComponent;
class UMaterialInterface;
class USkeletalMeshComponent;
class UStaticMesh;
class UStaticMeshComponent;
class UTextRenderComponent;
class UBDSMPlayer;

/** Something that BDSM makes in the game. Its name in the Outliner is its name in the mod's script. */
UCLASS(Abstract, HideCategories = (Actor, Cooking, Collision, HLOD, Input, LevelInstance, Networking, Physics, Rendering, Replication, WorldPartition))
class BDSMDEVKIT_API ABDSMActor : public AActor
{
	GENERATED_BODY()

public:
	ABDSMActor();
	virtual void OnConstruction(const FTransform& Transform) override;

protected:
	/** Text above the actor in the editor. */
	virtual FString GetCaption() const;

	UPROPERTY()
	TObjectPtr<UTextRenderComponent> Caption;
};

/** A place where a player starts, and returns to after falling off the map. Its centre is at the player's feet. */
UCLASS(meta = (DisplayName = "BDSM Player Start"))
class BDSMDEVKIT_API ABDSMPlayerStart : public ABDSMActor
{
	GENERATED_BODY()

public:
	ABDSMPlayerStart();
};

/** A place where a zombie can appear, inside a zombie zone. Its centre is on the floor. The game doesn't use it while a player can see it. */
UCLASS(meta = (DisplayName = "BDSM Zombie Spawn"))
class BDSMDEVKIT_API ABDSMZombieSpawn : public ABDSMActor
{
	GENERATED_BODY()

public:
	ABDSMZombieSpawn();
};

/** A place for your script: match:marker("name"). */
UCLASS(meta = (DisplayName = "BDSM Marker"))
class BDSMDEVKIT_API ABDSMMarker : public ABDSMActor
{
	GENERATED_BODY()

public:
	ABDSMMarker();
};

/** A box. Change its size with Extent or by scaling it. It can't be turned. */
UCLASS(Abstract)
class BDSMDEVKIT_API ABDSMBox : public ABDSMActor
{
	GENERATED_BODY()

public:
	ABDSMBox();
	virtual void OnConstruction(const FTransform& Transform) override;

	/** From the centre to each side, in centimetres. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM", meta = (ClampMin = "1"))
	FVector Extent = FVector(500);

	/** The full size in the world. */
	UFUNCTION(BlueprintPure, Category = "BDSM")
	FVector GetSize() const;

	UPROPERTY()
	TObjectPtr<UBoxComponent> Box;
};

/** Zombies appear at the zombie spawns in this box while a player is in it. */
UCLASS(meta = (DisplayName = "BDSM Zombie Zone"))
class BDSMDEVKIT_API ABDSMZombieZone : public ABDSMBox
{
	GENERATED_BODY()

public:
	ABDSMZombieZone();
};

/** Zombies can walk in this box. Without one, they can walk on the whole map. */
UCLASS(meta = (DisplayName = "BDSM Walkable Box"))
class BDSMDEVKIT_API ABDSMWalkable : public ABDSMBox
{
	GENERATED_BODY()

public:
	ABDSMWalkable();
};

DECLARE_DYNAMIC_MULTICAST_DELEGATE_OneParam(FBDSMPlayerEvent, UBDSMPlayer*, Player);
DECLARE_DYNAMIC_MULTICAST_DELEGATE_OneParam(FBDSMNameEvent, FString, Name);
DECLARE_DYNAMIC_MULTICAST_DELEGATE_OneParam(FBDSMWaveEvent, int32, Wave);

/** Starts an event when a player enters or the last one leaves: On Entered and On Left in the Level Blueprint, or map:on_event("name", ...) in your script. */
UCLASS(meta = (DisplayName = "BDSM Trigger"))
class BDSMDEVKIT_API ABDSMTrigger : public ABDSMBox
{
	GENERATED_BODY()

public:
	ABDSMTrigger();

	/** A player entered the box. */
	UPROPERTY(BlueprintAssignable, Category = "BDSM")
	FBDSMPlayerEvent OnEntered;

	/** The last player left the box. In your script, the event has the trigger's name with .left behind it. */
	UPROPERTY(BlueprintAssignable, Category = "BDSM")
	FBDSMPlayerEvent OnLeft;

	/** Off: again each time that a player enters the empty box. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	bool bOnce = true;

	/** The name of a gate that this opens for all players, or empty. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	FString OpensGate;
};

/** Starts an event when a player uses it with the game's interaction key: On Used in the Level Blueprint, or in your script as for a trigger. It can't be seen: place it on a mesh. Attached to an object that moves, it moves along. */
UCLASS(meta = (DisplayName = "BDSM Button"))
class BDSMDEVKIT_API ABDSMButton : public ABDSMActor
{
	GENERATED_BODY()

public:
	ABDSMButton();

	/** A player used the button. */
	UPROPERTY(BlueprintAssignable, Category = "BDSM")
	FBDSMPlayerEvent OnUsed;

	/** What the key does, up to 40 characters. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	FString Text = TEXT("USE");

	/** Off: players can use it again and again. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	bool bOnce = true;

	/** The name of a gate that this opens for all players, or empty. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	FString OpensGate;
};

/** Words that everyone can read in the game: a sign, or the picture of a screen. Set Text in the Level Blueprint changes them. They are lit like everything else. Attached to an object that moves, they move along. */
UCLASS(meta = (DisplayName = "BDSM Text"))
class BDSMDEVKIT_API ABDSMText : public ABDSMActor
{
	GENERATED_BODY()

public:
	ABDSMText();
	virtual void OnConstruction(const FTransform& Transform) override;

	/** What it says, up to 40 characters in one line. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	FString Text = TEXT("TEXT");

	/** The height of the letters in centimetres. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM", meta = (ClampMin = "1", ClampMax = "1000"))
	float Size = 30;

	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	FColor Colour = FColor::White;

	UPROPERTY()
	TObjectPtr<UTextRenderComponent> Words;
};

/** Something that Bodycam has, shown as a box of its size. */
UCLASS(Abstract)
class BDSMDEVKIT_API ABDSMGameThing : public ABDSMActor
{
	GENERATED_BODY()

public:
	ABDSMGameThing();

protected:
	void SetShape(const FVector& Middle, const FVector& Size);

	UPROPERTY()
	TObjectPtr<UStaticMeshComponent> Shape;
};

/** The game's zombie door, with its frame. Players push it open, and zombies break it. */
UCLASS(meta = (DisplayName = "BDSM Zombie Door"))
class BDSMDEVKIT_API ABDSMDoor : public ABDSMGameThing
{
	GENERATED_BODY()

public:
	ABDSMDoor();
};

/** The game's weapon box. */
UCLASS(meta = (DisplayName = "BDSM Weapon Box"))
class BDSMDEVKIT_API ABDSMWeaponBox : public ABDSMGameThing
{
	GENERATED_BODY()

public:
	ABDSMWeaponBox();

	/** On: the box with the player's own loadout. Off: a random weapon. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	bool bLoadout = false;
};

/** One of Bodycam's own meshes. The editor reads it from the installed game, or else shows a box of its size. The map only has its path. */
UCLASS(meta = (DisplayName = "BDSM Game Asset"))
class BDSMDEVKIT_API ABDSMGameAsset : public ABDSMActor
{
	GENERATED_BODY()

public:
	ABDSMGameAsset();
	virtual void OnConstruction(const FTransform& Transform) override;
	virtual void PostRegisterAllComponents() override;
	virtual void PostEditChangeProperty(FPropertyChangedEvent& Event) override;

	/** The asset's path, such as /Game/Folder/SM_Chair. Drag it from the folder Bodycam in the Content Browser. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	FString Asset;

	/** Whether players can walk into it. Many decals and small parts never have a collision. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	bool bSolid = true;

	/** Off: only the outline is shown in the editor, not the mesh or its box. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	bool bShowBox = true;

	/** How many of it there are along its own X, Y and Z, for floors, walls and rows. The game has each of them as a mesh of its own. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM", meta = (ClampMin = "1", ClampMax = "1000"))
	FIntVector Repeat = FIntVector(1);

	/** How far it is from one to the next, in centimetres. Where it is 0, they lie side by side. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	FVector Step = FVector::ZeroVector;

	/** How many there are with Repeat. */
	UFUNCTION(BlueprintPure, Category = "BDSM")
	int64 GetCount() const;

	/** Where each of them is, seen from this actor. */
	UFUNCTION(BlueprintPure, Category = "BDSM")
	TArray<FVector> GetPlaces() const;

	/** The middle of the mesh's box, seen from its own centre. From the asset list. */
	UPROPERTY(VisibleAnywhere, BlueprintReadOnly, Category = "BDSM")
	FVector Middle = FVector::ZeroVector;

	/** From the asset list. */
	UPROPERTY(VisibleAnywhere, BlueprintReadOnly, Category = "BDSM")
	FVector Size = FVector(100);

	/** Sets the asset, and its size from the list. Returns false if the list doesn't have it. */
	UFUNCTION(BlueprintCallable, Category = "BDSM")
	bool SetAsset(const FString& Path);

	/** Shows the real mesh, or else its picture if there is one. Never saved. */
	void UpdatePreview();

protected:
	virtual FString GetCaption() const override;

private:
	FVector GetStep() const;

	/** All but the first, with this material or the mesh's own. Never saved. */
	void UpdateCopies(UStaticMesh* Mesh, UMaterialInterface* Material, const FTransform& First);

	UPROPERTY(Transient, DuplicateTransient)
	TObjectPtr<UStaticMeshComponent> Preview;

	UPROPERTY(Transient, DuplicateTransient)
	TObjectPtr<UInstancedStaticMeshComponent> Copies;

	UPROPERTY()
	TObjectPtr<UBoxComponent> Outline;

	UPROPERTY()
	TObjectPtr<UStaticMeshComponent> Shape;
};

/**
 * One of Bodycam's own characters, or another animated mesh. The editor shows it if it can read the installed Bodycam, and a capsule otherwise.
 * It is only for show: it doesn't walk, players can walk through it, and it can't be hit.
 */
UCLASS(meta = (DisplayName = "BDSM Character"))
class BDSMDEVKIT_API ABDSMCharacter : public ABDSMActor
{
	GENERATED_BODY()

public:
	ABDSMCharacter();

	/** The path of a skeletal mesh of the game. The choice comes from the asset list, which the DEVKIT page makes. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM", meta = (GetOptions = "GetMeshes"))
	FString Mesh;

	/** The path of an animation of the game for the same skeleton. Empty: it doesn't move. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM", meta = (GetOptions = "GetAnimations"))
	FString Animation;

	/** Off: the animation is played only once. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	bool bLoop = true;

	/** The game's characters. */
	UFUNCTION(BlueprintPure, Category = "BDSM")
	TArray<FString> GetMeshes() const;

	/** The game's animations that fit the chosen mesh. */
	UFUNCTION(BlueprintPure, Category = "BDSM")
	TArray<FString> GetAnimations() const;

	virtual void OnConstruction(const FTransform& Transform) override;
	virtual void PostRegisterAllComponents() override;

	/** Shows the real character in its animation if they are read, or a capsule. */
	void UpdatePreview();

protected:
	virtual FString GetCaption() const override;

private:
	UPROPERTY(Transient, DuplicateTransient)
	TObjectPtr<USkeletalMeshComponent> Preview;

	UPROPERTY(Transient, DuplicateTransient)
	TObjectPtr<UAnimSequence> Shown;

	bool bShownLoop = false;
};

USTRUCT(BlueprintType)
struct FBDSMMaterial
{
	GENERATED_BODY()

	/** A material that is used in this level. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	TObjectPtr<UMaterialInterface> Material;

	/** The path of the game's material that is shown instead. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	FString GameMaterial;
};

/** What BDSM needs to know about this map. One in each level. */
UCLASS(meta = (DisplayName = "BDSM Map Settings"))
class BDSMDEVKIT_API ABDSMMapSettings : public ABDSMActor
{
	GENERATED_BODY()

public:
	ABDSMMapSettings();
	virtual void PostRegisterAllComponents() override;
	virtual bool CanEditChange(const FProperty* Property) const override;

	/** Another player joined the match. Those who are there from the start don't start it. */
	UPROPERTY(BlueprintAssignable, Category = "BDSM")
	FBDSMPlayerEvent OnPlayerJoined;

	/** Another player left the match. */
	UPROPERTY(BlueprintAssignable, Category = "BDSM")
	FBDSMNameEvent OnPlayerLeft;

	/** A wave of the game started, in modes with zombies. */
	UPROPERTY(BlueprintAssignable, Category = "BDSM")
	FBDSMWaveEvent OnWaveStarted;

	/** The mod's folder and id: lower case letters, digits, - and _. In a project from BDSM, it comes from mod.toml. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	FString Id = TEXT("my-map");

	/** The name that players see. In a project from BDSM, it comes from mod.toml; change it on the DEVKIT page. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	FString Title = TEXT("My Map");

	/** The game's map that is loaded below this one. It decides which modes can be played. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	FString Base = TEXT("Asylum");

	/** Hides the game's map, with its sun and sky. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	bool bHideBase = true;

	/** Shows some of the game's materials instead of your own ones. */
	UPROPERTY(EditAnywhere, BlueprintReadWrite, Category = "BDSM")
	TArray<FBDSMMaterial> Materials;
};

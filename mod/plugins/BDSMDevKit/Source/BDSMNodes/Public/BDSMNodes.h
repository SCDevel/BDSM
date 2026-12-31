#pragma once

#include "CoreMinimal.h"
#include "Engine/LatentActionManager.h"
#include "Kismet/BlueprintFunctionLibrary.h"
#include "BDSMNodes.generated.h"

class AActor;

/** A player in the match. It stays the same as long as they are in the game. */
UCLASS(BlueprintType, NotBlueprintable, meta = (DisplayName = "BDSM Player"))
class BDSMNODES_API UBDSMPlayer : public UObject
{
	GENERATED_BODY()
};

/**
 * What a Level Blueprint can do in Bodycam. Nothing happens in Unreal itself: the export writes the text in BDSMLua,
 * with the values of the inputs; {@then} is what comes after a node that takes time. The other words with BDSM name an input that must be something of the level: an actor of
 * a gate, an object, a zombie zone or a marker, or a file in the project's folder Sounds.
 */
UCLASS()
class BDSMNODES_API UBDSMNodes : public UBlueprintFunctionLibrary
{
	GENERATED_BODY()

public:
	/** Opens a gate for all players: it can't be seen, and everyone can walk through. A gate is each actor with the tag Gate. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Gates", meta = (BDSMLua = "match:open_gate({Gate})", BDSMGate = "Gate"))
	static void OpenGate(AActor* Gate) {}

	/** Closes a gate again. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Gates", meta = (BDSMLua = "match:close_gate({Gate})", BDSMGate = "Gate"))
	static void CloseGate(AActor* Gate) {}

	/** Whether a gate is open now. */
	UFUNCTION(BlueprintPure, Category = "BDSM|Gates", meta = (BDSMLua = "match:is_gate_open({Gate})", BDSMGate = "Gate"))
	static bool IsGateOpen(AActor* Gate) { return false; }

	/** Hides a mesh, game asset, character or light of the level for all players, who can then walk through its place. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Objects", meta = (BDSMLua = "match:hide({Object})", BDSMObject = "Object"))
	static void HideObject(AActor* Object) {}

	/** Shows it again. To have it hidden at first, use Hide Object after Event BeginPlay. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Objects", meta = (BDSMLua = "match:show({Object})", BDSMObject = "Object"))
	static void ShowObject(AActor* Object) {}

	/**
	 * Moves and turns a mesh, game asset, character, light or gate for all players, who can stand on it. What is attached to it in the level moves along.
	 * Completed runs when it has arrived, but not if another node moved or stopped it before.
	 * @param Offset    how far from its place in the level, in centimetres. 0 is its place in the level, not where it is now
	 * @param Turn      how far it turns around its pivot, seen from how it is turned in the level. It always takes the shorter way
	 * @param Seconds   how long it takes. 0 is at once
	 * @param bSmooth   it starts and ends slowly
	 */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Movement", meta = (Latent, LatentInfo = "Info", BDSMLua = "B.move({Object}, {Offset}, {Turn}, {Seconds}, {bSmooth}, {@then})", BDSMMover = "Object"))
	static void MoveObject(AActor* Object, FVector Offset, FRotator Turn, FLatentActionInfo Info, double Seconds = 1, bool bSmooth = true) {}

	/** Moves an object back to its place in the level. Completed runs when it has arrived, but not if another node moved or stopped it before. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Movement", meta = (Latent, LatentInfo = "Info", BDSMLua = "B.move({Object}, nil, nil, {Seconds}, {bSmooth}, {@then})", BDSMMover = "Object"))
	static void MoveObjectBack(AActor* Object, FLatentActionInfo Info, double Seconds = 1, bool bSmooth = true) {}

	/** Stops an object where it is now. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Movement", meta = (BDSMLua = "B.stop({Object})", BDSMMover = "Object"))
	static void StopObject(AActor* Object) {}

	/** Whether an object moves now. */
	UFUNCTION(BlueprintPure, Category = "BDSM|Movement", meta = (BDSMLua = "match:is_moving({Object})", BDSMMover = "Object"))
	static bool IsObjectMoving(AActor* Object) { return false; }

	/**
	 * Plays a Level Sequence of the level for all players. Only movements of meshes, game assets, characters and lights are exported. They stay where it ends.
	 * Completed runs when it is over, but not if it loops, or was started again or stopped before.
	 * @param Sequence   the actor of the Level Sequence: drag the sequence from the Content Browser into the level
	 */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Movement", meta = (Latent, LatentInfo = "Info", BDSMLua = "B.play({Sequence}, {@seconds}, {bLoop}, {@then})", BDSMSequence = "Sequence"))
	static void PlaySequence(AActor* Sequence, FLatentActionInfo Info, bool bLoop = false) {}

	/** Stops a Level Sequence. What it moved stays where it is now; Move Object Back takes something to its place in the level. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Movement", meta = (BDSMLua = "B.stop_playing({Sequence})", BDSMSequence = "Sequence"))
	static void StopSequence(AActor* Sequence) {}

	/** Lets a BDSM Character play another animation of the game for all players. It must be for the same skeleton. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Objects", meta = (BDSMLua = "match:animate({Character}, {Animation}, { loop = {bLoop} })", BDSMCharacter = "Character", BDSMAnimation = "Animation"))
	static void PlayAnimation(AActor* Character, UPARAM(meta = (GetOptions = "/Script/BDSMDevKit.BDSMMapLibrary.GetGameAnimations")) const FString& Animation, bool bLoop = true) {}

	/** Locks a BDSM Button for all players: nobody sees or can use it. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Buttons", meta = (BDSMLua = "match:lock_button({Button})", BDSMButton = "Button"))
	static void LockButton(AActor* Button) {}

	/** Unlocks it again. One with Once that was used can then be used again. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Buttons", meta = (BDSMLua = "match:unlock_button({Button})", BDSMButton = "Button"))
	static void UnlockButton(AActor* Button) {}

	/** Changes what a BDSM Button says, for all players: 1 to 40 characters, in one line. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Buttons", meta = (BDSMLua = "match:set_button_text({Button}, {Text})", BDSMButton = "Button"))
	static void SetButtonText(AActor* Button, const FString& Text) {}

	/** Changes what a BDSM Text says, for all players: 1 to 40 characters, in one line. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Objects", meta = (BDSMLua = "match:set_text({Sign}, {Text})", BDSMText = "Sign"))
	static void SetText(AActor* Sign, const FString& Text) {}

	/** Turns a light of the level on for all players. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Lights", meta = (BDSMLua = "match:show({Light})", BDSMLight = "Light"))
	static void TurnLightOn(AActor* Light) {}

	/** Turns a light of the level off for all players. Lights are on at first. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Lights", meta = (BDSMLua = "match:hide({Light})", BDSMLight = "Light"))
	static void TurnLightOff(AActor* Light) {}

	/** Whether a light is on now. */
	UFUNCTION(BlueprintPure, Category = "BDSM|Lights", meta = (BDSMLua = "not match:is_gate_open({Light})", BDSMLight = "Light"))
	static bool IsLightOn(AActor* Light) { return true; }

	/** Shows a text at the top of the screen of all players, for three seconds. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Messages", meta = (BDSMLua = "B.message({Text})"))
	static void ShowMessage(const FString& Text) {}

	/** Shows a text at the top of one player's screen, for three seconds. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Messages", meta = (BDSMLua = "B.message_to({Player}, {Text})"))
	static void ShowMessageToPlayer(UBDSMPlayer* Player, const FString& Text) {}

	/** Everyone who is in the game now, without bots. */
	UFUNCTION(BlueprintPure, Category = "BDSM|Players", meta = (BDSMLua = "B.players()"))
	static TArray<UBDSMPlayer*> GetPlayers() { return {}; }

	/** How many players are in the game now, without bots. */
	UFUNCTION(BlueprintPure, Category = "BDSM|Players", meta = (BDSMLua = "#B.players()"))
	static int32 GetNumberOfPlayers() { return 0; }

	/** The player's name, or an empty text if the game doesn't know it. */
	UFUNCTION(BlueprintPure, Category = "BDSM|Players", meta = (BDSMLua = "B.name_of({Player})"))
	static FString GetPlayerName(UBDSMPlayer* Player) { return FString(); }

	/** Where a player is in the game's world, as for Get Marker Place; 0, 0, 0 for one who is not alive. */
	UFUNCTION(BlueprintPure, Category = "BDSM|Players", meta = (BDSMLua = "B.location({Player})"))
	static FVector GetPlayerLocation(UBDSMPlayer* Player) { return FVector::ZeroVector; }

	/** Whether a player is in the game and alive. */
	UFUNCTION(BlueprintPure, Category = "BDSM|Players", meta = (BDSMLua = "B.pawn({Player}) ~= nil"))
	static bool IsPlayerAlive(UBDSMPlayer* Player) { return false; }

	/** Takes a living player to a marker, whose centre is at their feet. Two players at the same marker get in each other's way. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Players", meta = (BDSMLua = "B.teleport({Player}, {Marker})", BDSMMarker = "Marker"))
	static void TeleportPlayer(UBDSMPlayer* Player, AActor* Marker) {}

	/** Plays a sound for all players: one of the game's own, or a WAV file from the project's folder Sounds. It has no direction. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Sounds", meta = (BDSMLua = "match:fire(\"blueprint.sound\", {Sound})", BDSMSound = "Sound"))
	static void PlaySoundForAll(UPARAM(meta = (GetOptions = "/Script/BDSMDevKit.BDSMMapLibrary.GetSounds")) const FString& Sound) {}

	/**
	 * Plays a sound at a marker: one of the game's own, or a WAV file from the project's folder Sounds. Players hear from where the game's
	 * sounds come. A WAV file has no direction, and each player hears it as loud as their distance is at the start.
	 * @param Distance   how far away nobody hears it any more, in centimetres
	 */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Sounds", meta = (BDSMLua = "B.sound_at({Sound}, {Marker}, {Distance})", BDSMSound = "Sound", BDSMMarker = "Marker"))
	static void PlaySoundAtMarker(UPARAM(meta = (GetOptions = "/Script/BDSMDevKit.BDSMMapLibrary.GetSounds")) const FString& Sound, AActor* Marker, double Distance = 3000) {}

	/** Stops a sound for all players, wherever it plays. Some of the game's sounds don't end by themselves. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Sounds", meta = (BDSMLua = "match:fire(\"blueprint.quiet\", {Sound})", BDSMSound = "Sound"))
	static void StopSoundForAll(UPARAM(meta = (GetOptions = "/Script/BDSMDevKit.BDSMMapLibrary.GetSounds")) const FString& Sound) {}

	/** Which of the game's waves it is. 0 before the first one, and in modes without zombies. The BDSM Map Settings have the event On Wave Started. */
	UFUNCTION(BlueprintPure, Category = "BDSM|Zombies", meta = (BDSMLua = "(match:wave() or 0)"))
	static int32 GetCurrentWave() { return 0; }

	/** Zombies appear in the zone again. Zones are on at first. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Zombies", meta = (BDSMLua = "match:zone({Zone}, true)", BDSMZone = "Zone"))
	static void SwitchZoneOn(AActor* Zone) {}

	/** No more zombies appear in the zone. Those that are already there stay. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Zombies", meta = (BDSMLua = "match:zone({Zone}, false)", BDSMZone = "Zone"))
	static void SwitchZoneOff(AActor* Zone) {}

	/** Where a marker is in the game's world. */
	UFUNCTION(BlueprintPure, Category = "BDSM|Script", meta = (BDSMLua = "B.place({Marker})", BDSMMarker = "Marker"))
	static FVector GetMarkerPlace(AActor* Marker) { return FVector::ZeroVector; }

	/** Starts an event of your own script, main.lua, for all players: map:on_event("name", ...). The name has only letters, digits, dots, - and _. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Script", meta = (BDSMLua = "match:fire({Name}, {Value})"))
	static void StartScriptEvent(const FString& Name, const FString& Value) {}

	/** The files in the project's folder Sounds. */
	UFUNCTION()
	static TArray<FString> GetSoundNames();
};

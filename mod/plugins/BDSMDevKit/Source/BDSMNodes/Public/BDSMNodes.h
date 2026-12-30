#pragma once

#include "CoreMinimal.h"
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
 * with the values of the inputs. The other words with BDSM name an input that must be something of the level: an actor of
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

	/** Hides a mesh or game asset of the level for all players, who can then walk through its place. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Objects", meta = (BDSMLua = "match:hide({Object})", BDSMObject = "Object"))
	static void HideObject(AActor* Object) {}

	/** Shows it again. To have it hidden at first, use Hide Object after Event BeginPlay. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Objects", meta = (BDSMLua = "match:show({Object})", BDSMObject = "Object"))
	static void ShowObject(AActor* Object) {}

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

	/** Takes a living player to a marker, whose centre is at their feet. Two players at the same marker get in each other's way. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Players", meta = (BDSMLua = "B.teleport({Player}, {Marker})", BDSMMarker = "Marker"))
	static void TeleportPlayer(UBDSMPlayer* Player, AActor* Marker) {}

	/** Plays a WAV file from the project's folder Sounds for all players. It has no direction. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Sounds", meta = (BDSMLua = "match:fire(\"blueprint.sound\", {Sound})", BDSMSound = "Sound"))
	static void PlaySoundForAll(UPARAM(meta = (GetOptions = "GetSoundNames")) const FString& Sound) {}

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

	/** The files that Play Sound For All can play. */
	UFUNCTION()
	static TArray<FString> GetSoundNames();
};

#pragma once

#include "CoreMinimal.h"
#include "Kismet/BlueprintFunctionLibrary.h"
#include "BDSMNodes.generated.h"

class AActor;

/**
 * What a Level Blueprint can do in Bodycam. Nothing happens in Unreal itself: the export writes the text in BDSMLua,
 * with the values of the inputs. An input in BDSMGate must be an actor that belongs to a gate.
 */
UCLASS()
class BDSMNODES_API UBDSMNodes : public UBlueprintFunctionLibrary
{
	GENERATED_BODY()

public:
	/** Opens a gate for all players: it can't be seen, and everyone can walk through. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Gates", meta = (BDSMLua = "match:open_gate({Gate})", BDSMGate = "Gate"))
	static void OpenGate(AActor* Gate) {}

	/** Closes a gate again. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Gates", meta = (BDSMLua = "match:close_gate({Gate})", BDSMGate = "Gate"))
	static void CloseGate(AActor* Gate) {}

	/** Shows a text at the top of the screen of all players, for three seconds. */
	UFUNCTION(BlueprintCallable, Category = "BDSM|Messages", meta = (BDSMLua = "B.message({Text})"))
	static void ShowMessage(const FString& Text) {}
};

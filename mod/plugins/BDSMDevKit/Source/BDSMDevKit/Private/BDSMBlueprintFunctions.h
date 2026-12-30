#pragma once

#include "CoreMinimal.h"

/**
 * The Lua for Unreal's own Blueprint functions. {A} is the value of the input A, and {@Item} the default of the type of
 * the output Item. A text that starts with = gives a table with the outputs by name.
 */
BDSMDEVKIT_API const TMap<FName, FString>& GetBDSMFunctions();

#pragma once

#include "CoreMinimal.h"

/** Starts Bodycam with the map of this project. */
namespace BDSMLaunch
{
	/** Why the map can't be started now, or empty. */
	FText GetProblem();

	/** Starts BDSM, which turns the mod on for this time and hosts its map. It stays open when Unreal closes. Returns what went wrong, or empty.
	 * Until Bodycam closes, Unreal's views stand still. Calls Closed then, with whether the game had started. */
	FText Launch(TFunction<void(bool bStarted)> Closed);

	/** The free graphics memory in GB, or a negative number if that is unknown. */
	double GetFreeGraphicsMemory();

	void Stop();
}

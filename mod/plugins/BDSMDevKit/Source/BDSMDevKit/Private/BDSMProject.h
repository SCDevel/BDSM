#pragma once

#include "CoreMinimal.h"

/** The mod that this Unreal project makes. BDSM puts both into one folder: projects/<id>. */
namespace BDSMProject
{
	/** The folder of the mod, or empty if BDSM didn't make this project. */
	FString GetFolder();

	/** The text of a key at the start of a TOML file, before its first table; empty if there is none. */
	FString ReadValue(const FString& File, const FString& Key);

	/** Tells BDSM that the project is open, until Stop. */
	void Start();
	void Stop();
}

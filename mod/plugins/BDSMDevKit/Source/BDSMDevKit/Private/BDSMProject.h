#pragma once

#include "CoreMinimal.h"

/** The mod that this Unreal project makes. BDSM puts both into one folder: projects/<id>. */
namespace BDSMProject
{
	/** The folder of the mod, or empty if BDSM didn't make this project. */
	FString GetFolder();

	/** The text of a key at the start of a TOML file, before its first table; empty if there is none. */
	FString ReadValue(const FString& File, const FString& Key);

	/** Asks BDSM to install the mod: at once if the game runs, or else at its next start. Returns why that is not possible, or empty. */
	FString AskToInstall();

	/** What became of it. The text says why it failed. */
	enum class EInstall { Waiting, Done, Failed };
	EInstall GetInstall(FString& Problem);

	/** Tells BDSM that the project is open, until Stop. */
	void Start();
	void Stop();
}

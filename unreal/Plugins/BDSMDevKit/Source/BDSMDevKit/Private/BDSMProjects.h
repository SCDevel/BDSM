#pragma once

#include "CoreMinimal.h"

/** Opens the projects that BDSM asks for: OPEN in Bodycam's DEVKIT page. */
namespace BDSMProjects
{
	/** Tells BDSM where Unreal is, and in the editor also waits for requests. */
	void Start();
	void Stop();

	/** Opens the level of a project in this BDSM folder, and makes it the first time. */
	bool Open(const FString& Folder, const FString& Id, FString& Problem);

	/** Writes what tells BDSM that this project belongs to the level, if it is new. */
	bool Describe(const FString& Project, const FString& Level);
}

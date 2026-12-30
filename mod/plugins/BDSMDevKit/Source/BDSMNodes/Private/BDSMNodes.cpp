#include "BDSMNodes.h"

#include "HAL/FileManager.h"
#include "Misc/Paths.h"

TArray<FString> UBDSMNodes::GetSoundNames()
{
	TArray<FString> Names;
	IFileManager::Get().FindFiles(Names, *(FPaths::ProjectDir() / TEXT("Sounds/*.wav")), true, false);
	Names.Sort();
	return Names;
}

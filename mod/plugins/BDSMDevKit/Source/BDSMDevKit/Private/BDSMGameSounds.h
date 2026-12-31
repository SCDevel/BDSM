#pragma once

#include "CoreMinimal.h"

/** One of the game's sounds, ready to be heard. */
struct FBDSMSound
{
	int32 Channels = 0, Rate = 0;
	TArray<uint8> Samples; // 16 bits each
	double GetLength() const { return Channels && Rate ? Samples.Num() / 2.0 / Channels / Rate : 0; }
};

/** Bodycam's own sounds, to listen to them in Unreal. They are read from the installed game, and only exist in memory. */
namespace BDSMGameSounds
{
	/** Reads a sound. Of a cue, which chooses and mixes others while the game runs, it is one of those. */
	bool Read(const FString& Path, FBDSMSound& Sound);

	/** Plays it in Unreal, once. Another one stops. False if it can't be read. */
	bool Play(const FString& Path);
	void Stop();
	bool IsPlaying(const FString& Path);
}

#pragma once

#include "CoreMinimal.h"

class AActor;
class ALevelSequenceActor;

/** What a Level Sequence of the level moves. The game can't load the sequence itself, so the map has its movements as numbers. */
struct FBDSMSequence
{
	/** Where an actor is at a time in seconds, seen from its place in the level, and how it is turned from there. */
	struct FKey
	{
		double Time = 0;
		FVector Offset = FVector::ZeroVector;
		FRotator Turn = FRotator::ZeroRotator;
	};

	struct FTrack
	{
		const AActor* Actor = nullptr;
		TArray<FKey> Keys;
	};

	explicit FBDSMSequence(ALevelSequenceActor* Actor);

	/** How long it takes, in seconds. */
	static double GetLength(const ALevelSequenceActor& Actor);

	ALevelSequenceActor* Actor;
	double Seconds = 0;
	TArray<FTrack> Tracks;
	TArray<FString> LeftOut; // what isn't exported, each for a warning
};

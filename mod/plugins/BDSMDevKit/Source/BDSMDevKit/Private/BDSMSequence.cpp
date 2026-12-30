#include "BDSMSequence.h"

#include "BDSMActors.h"
#include "Channels/MovieSceneChannelProxy.h"
#include "Channels/MovieSceneDoubleChannel.h"
#include "Components/LightComponentBase.h"
#include "Components/StaticMeshComponent.h"
#include "GameFramework/Actor.h"
#include "LevelSequence.h"
#include "LevelSequenceActor.h"
#include "MovieScene.h"
#include "Sections/MovieScene3DTransformSection.h"
#include "Tracks/MovieScene3DTransformTrack.h"
#include "UniversalObjectLocatorResolveParams.h"

namespace
{
	constexpr double StepsPerSecond = 30;
	constexpr int32 LongestGap = 300; // steps between two keys, because each one in between is looked at again and again
	// What a left out key may change, in centimetres and degrees.
	constexpr double SameOffset = 0.1, SameTurn = 0.05;

	using FKey = FBDSMSequence::FKey;

	/** The local transform that a track gives at a time. What it has no keys for stays as it is in Transform. */
	void Evaluate(const UMovieScene3DTransformTrack& Track, FFrameTime Time, FVector& Location, FRotator& Rotation)
	{
		// Before the first section and after the last one, the nearest place counts.
		const UMovieSceneSection* Best = nullptr;
		FFrameTime At = Time;
		double Nearest = TNumericLimits<double>::Max();
		for (const UMovieSceneSection* Section : Track.GetAllSections())
		{
			if (!Section->IsActive()) continue;
			const TRange<FFrameNumber> Range = Section->GetRange();
			FFrameTime Inside = Time;
			if (Range.HasLowerBound()) Inside = FMath::Max(Inside, FFrameTime(Range.GetLowerBoundValue()));
			if (Range.HasUpperBound()) Inside = FMath::Min(Inside, FFrameTime(Range.GetUpperBoundValue()));
			const double Away = FMath::Abs((Inside - Time).AsDecimal());
			// In a row above, sections win.
			if (Away < Nearest || (Away == Nearest && Best && Section->GetRowIndex() < Best->GetRowIndex()))
			{
				Best = Section;
				Nearest = Away;
				At = Inside;
			}
		}
		if (!Best) return;
		const auto Read = [&](const TCHAR* Name, double& Value)
		{
			const FMovieSceneDoubleChannel* Channel = Best->GetChannelProxy().GetChannelByName<FMovieSceneDoubleChannel>(Name).Get();
			double Found;
			if (Channel && Channel->Evaluate(At, Found)) Value = Found;
		};
		Read(TEXT("Location.X"), Location.X);
		Read(TEXT("Location.Y"), Location.Y);
		Read(TEXT("Location.Z"), Location.Z);
		Read(TEXT("Rotation.X"), Rotation.Roll);
		Read(TEXT("Rotation.Y"), Rotation.Pitch);
		Read(TEXT("Rotation.Z"), Rotation.Yaw);
	}

	/** Between two entries, the game moves at the same speed and turns the shorter way. */
	bool IsBetween(const FKey& From, const FKey& To, const FKey& Key)
	{
		const double Part = (Key.Time - From.Time) / (To.Time - From.Time);
		if (!FMath::Lerp(From.Offset, To.Offset, Part).Equals(Key.Offset, SameOffset)) return false;
		return (From.Turn + (To.Turn - From.Turn).GetNormalized() * Part).Equals(Key.Turn, SameTurn);
	}

	/** Leaves out keys that the game gets by itself. */
	TArray<FKey> Simplify(const TArray<FKey>& All)
	{
		TArray<FKey> Kept = { All[0] };
		for (int32 First = 0, Next = 1; First < All.Num() - 1; First = Next)
		{
			for (Next = First + 1; Next + 1 < All.Num() && Next - First < LongestGap; ++Next)
			{
				bool bGood = true;
				// Half a turn at once would have no shorter way.
				bGood &= (All[Next + 1].Turn - All[First].Turn).GetNormalized().GetManhattanDistance(FRotator::ZeroRotator) < 170;
				for (int32 Middle = First + 1; Middle <= Next && bGood; ++Middle) bGood = IsBetween(All[First], All[Next + 1], All[Middle]);
				if (!bGood) break;
			}
			Kept.Add(All[Next]);
		}
		return Kept;
	}
}

double FBDSMSequence::GetLength(const ALevelSequenceActor& Actor)
{
	const ULevelSequence* Sequence = Actor.GetSequence();
	const UMovieScene* Movie = Sequence ? Sequence->GetMovieScene() : nullptr;
	if (!Movie) return 0;
	const TRange<FFrameNumber> Range = Movie->GetPlaybackRange();
	if (!Range.HasLowerBound() || !Range.HasUpperBound()) return 0;
	return Movie->GetTickResolution().AsSeconds(FFrameTime(Range.GetUpperBoundValue() - Range.GetLowerBoundValue()));
}

FBDSMSequence::FBDSMSequence(ALevelSequenceActor* InActor) : Actor(InActor), Seconds(GetLength(*InActor))
{
	const ULevelSequence* Sequence = Actor->GetSequence();
	const UMovieScene* Movie = Sequence ? Sequence->GetMovieScene() : nullptr;
	if (!Movie || Seconds <= 0) return;
	const FFrameRate Rate = Movie->GetTickResolution();
	const FFrameNumber First = Movie->GetPlaybackRange().GetLowerBoundValue();
	if (!Movie->GetTracks().IsEmpty()) LeftOut.AddUnique(TEXT("has tracks for the whole sequence, such as cameras, sounds or other sequences"));
	for (const FMovieSceneBinding& Binding : Movie->GetBindings())
	{
		TArray<UObject*, TInlineAllocator<1>> Found;
		Sequence->LocateBoundObjects(Binding.GetObjectGuid(), UE::UniversalObjectLocator::FResolveParams(Actor->GetWorld()), nullptr, Found);
		const AActor* Moved = Found.IsEmpty() ? nullptr : Cast<AActor>(Found[0]);
		for (const UMovieSceneTrack* One : Binding.GetTracks())
		{
			const UMovieScene3DTransformTrack* Track = Cast<UMovieScene3DTransformTrack>(One);
			if (!Track || !Moved)
			{
				LeftOut.AddUnique(!Track ? FString::Printf(TEXT("has a track %s"), *One->GetDisplayName().ToString()) : FString(TEXT("moves something that is not an actor of the level")));
				continue;
			}
			const bool bUsable = Moved->IsA<ABDSMGameAsset>() || (!Moved->IsA<ABDSMActor>() && (Moved->FindComponentByClass<UStaticMeshComponent>() || Moved->FindComponentByClass<ULightComponentBase>()));
			if (!bUsable)
			{
				LeftOut.AddUnique(FString::Printf(TEXT("moves %s, but only meshes, game assets and lights can move"), *Moved->GetActorLabel()));
				continue;
			}
			for (const UMovieSceneSection* Section : Track->GetAllSections())
			{
				const FOptionalMovieSceneBlendType Blend = Section->GetBlendType();
				if (Blend.IsValid() && Blend.Get() != EMovieSceneBlendType::Absolute) LeftOut.AddUnique(TEXT("has a section that is added to others"));
			}
			const FTransform Placed = Moved->GetActorTransform();
			const AActor* Parent = Moved->GetAttachParentActor();
			const FTransform Around = Parent ? Parent->GetActorTransform() : FTransform::Identity;
			const FTransform Own = Placed.GetRelativeTransform(Around);
			TArray<FKey> Keys;
			const int32 Steps = FMath::Clamp(FMath::CeilToInt32(Seconds * StepsPerSecond), 1, 3600 * int32(StepsPerSecond));
			for (int32 Step = 0; Step <= Steps; ++Step)
			{
				const double Time = Seconds * Step / Steps;
				FVector Location = Own.GetLocation();
				FRotator Rotation = Own.Rotator();
				Evaluate(*Track, FFrameTime(First) + Rate.AsFrameTime(Time), Location, Rotation);
				const FTransform Now = FTransform(Rotation, Location) * FTransform(Around.GetRotation(), Around.GetLocation(), Around.GetScale3D());
				Keys.Add({ Time, Now.GetLocation() - Placed.GetLocation(), (Now.GetRotation() * Placed.GetRotation().Inverse()).Rotator().GetNormalized() });
			}
			Tracks.Add({ Moved, Simplify(Keys) });
		}
	}
}

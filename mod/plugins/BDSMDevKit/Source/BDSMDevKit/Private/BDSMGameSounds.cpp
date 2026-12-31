#include "BDSMGameSounds.h"

#include "AudioDecompress.h"
#include "BDSMGameFiles.h"
#include "Containers/Ticker.h"
#include "Editor.h"
#include "Interfaces/IAudioFormat.h"
#include "Modules/ModuleManager.h"
#include "Serialization/BulkData.h"
#include "Sound/SoundCue.h"
#include "Sound/SoundWave.h"
#include "Sound/SoundWaveProcedural.h"
#include "Sound/StreamedAudioChunkSeekTable.h"
#include "UObject/StrongObjectPtr.h"

namespace
{
	struct FPacked
	{
		FName Format;
		TArray<uint8> Data;
	};

	// What USoundWave::Serialize reads after the properties. Unreal's own code would take the settings of this project
	// for those of the game, and keep the data where only a player for streams finds it.
	void ReadPacked(USoundWave& Wave, FArchive& Reader, FPacked& Packed)
	{
		constexpr uint32 Cooked = 1, HasSeekOffset = 2;
		constexpr int32 MostChunks = 10000;
		uint32 Flags = 0;
		Reader << Flags;
		if (!(Flags & Cooked)) return Reader.SetError();
		int32 Points = 0;
		Reader << Points;
		for (int32 Index = 0; Index < Points && !Reader.IsError(); ++Index)
		{
			FSoundWaveCuePoint Unused;
			FSoundWaveCuePoint::StaticStruct()->SerializeItem(Reader, &Unused, nullptr);
		}
		const auto Add = [&Packed](FByteBulkData& Bulk, int64 Size, bool bTable)
		{
			if (Size > Bulk.GetBulkDataSize() || Size <= 0) return;
			const uint8* Data = static_cast<const uint8*>(Bulk.LockReadOnly());
			// A table to find places in the sound can come first.
			uint32 Skip = 0;
			FStreamedAudioChunkSeekTable Unused;
			if (!bTable || (FStreamedAudioChunkSeekTable::Parse(Data, uint32(Size), Skip, Unused) && Skip <= Size)) Packed.Data.Append(Data + Skip, Size - Skip);
			Bulk.Unlock();
		};
		// A short sound can be in one piece.
		const bool bWhole = Wave.LoadingBehavior == ESoundWaveLoadingBehavior::ForceInline;
		int32 Count = 0;
		if (bWhole)
		{
			Reader << Count;
			for (int32 Index = 0; Index < Count && !Reader.IsError(); ++Index)
			{
				FByteBulkData Bulk;
				Reader << Packed.Format;
				Bulk.Serialize(Reader, &Wave, INDEX_NONE, false);
				if (Index == 0) Add(Bulk, Bulk.GetBulkDataSize(), false);
			}
		}
		FGuid Unused;
		Reader << Unused;
		if (bWhole) return;
		Reader << Count << Packed.Format;
		if (Count < 0 || Count > MostChunks) return Reader.SetError();
		for (int32 Index = 0; Index < Count && !Reader.IsError(); ++Index)
		{
			FByteBulkData Bulk;
			int32 Size = 0, Used = 0;
			uint32 Seek = 0;
			Reader << Flags;
			Bulk.Serialize(Reader, &Wave, Index, false);
			Reader << Size << Used;
			if (Flags & HasSeekOffset) Reader << Seek;
			Add(Bulk, Used, (Flags & HasSeekOffset) != 0);
		}
	}

	// Unreal's function for a whole file only works for sounds of its own, and the one used here begins with the header.
	struct FAtStart : IStreamedCompressedInfo
	{
		static void Set(ICompressedAudioInfo& Decoder)
		{
			IStreamedCompressedInfo& Own = static_cast<IStreamedCompressedInfo&>(Decoder);
			Own.*(&FAtStart::SrcBufferOffset) = Own.*(&FAtStart::AudioDataOffset);
		}
	};

	bool ReadWave(const FString& Path, FBDSMSound& Sound)
	{
		FPacked Packed;
		BDSMGameFiles::FOptions Options;
		Options.bOnlyProperties = true;
		Options.After = [&Packed](UObject* Object, FArchive& Reader) { ReadPacked(*CastChecked<USoundWave>(Object), Reader, Packed); };
		const USoundWave* Wave = BDSMGameFiles::Read<USoundWave>(Path, [](const FString&, const UClass*) { return nullptr; }, Options);
		if (!Wave || Packed.Data.IsEmpty()) return false;
		// Without a sound output, Unreal has not loaded it yet.
		FModuleManager::Get().LoadModule(TEXT("BinkAudioDecoder"));
		// The name has the settings of the encoder behind it.
		FString Format = Packed.Format.ToString(), Unused;
		Format.Split(TEXT("_"), &Format, &Unused);
		const TUniquePtr<ICompressedAudioInfo> Decoder(IAudioInfoFactoryRegistry::Get().Create(FName(*Format)));
		FSoundQualityInfo Info;
		FMemory::Memzero(Info);
		constexpr uint32 Most = 1 << 30;
		if (!Decoder || !Decoder->IsStreamedCompressedInfo() || !Decoder->ReadCompressedInfo(Packed.Data.GetData(), Packed.Data.Num(), &Info) || !Info.NumChannels || !Info.SampleRate || !Info.SampleDataSize || Info.SampleDataSize > Most)
		{
			UE_LOG(LogTemp, Display, TEXT("BDSM: %s can't be played; its format is %s"), *Path, *Format);
			return false;
		}
		Sound.Channels = Info.NumChannels;
		Sound.Rate = Info.SampleRate;
		Sound.Samples.SetNumZeroed(Info.SampleDataSize);
		FAtStart::Set(*Decoder);
		Decoder->ReadCompressedData(Sound.Samples.GetData(), false, Info.SampleDataSize);
		return true;
	}

	TStrongObjectPtr<USoundWaveProcedural> Playing;
	FString PlayingPath;
	FTSTicker::FDelegateHandle End;
}

bool BDSMGameSounds::Read(const FString& Path, FBDSMSound& Sound)
{
	const UClass* Class = BDSMGameFiles::GetClass(Path);
	if (!Class) return false;
	if (Class->IsChildOf<USoundWave>()) return ReadWave(Path, Sound);
	if (!Class->IsChildOf<USoundCue>()) return false;
	TArray<FString> Waves = BDSMGameFiles::GetUsed(Path).FilterByPredicate([](const FString& Used)
	{
		const UClass* Own = BDSMGameFiles::GetClass(Used);
		return Own && Own->IsChildOf<USoundWave>();
	});
	return !Waves.IsEmpty() && ReadWave(Waves[FMath::RandHelper(Waves.Num())], Sound);
}

bool BDSMGameSounds::Play(const FString& Path)
{
	Stop();
	FBDSMSound Sound;
	if (!GEditor || !Read(Path, Sound)) return false;
	Playing.Reset(NewObject<USoundWaveProcedural>(GetTransientPackage(), NAME_None, RF_Transient));
	Playing->SetSampleRate(Sound.Rate);
	Playing->NumChannels = Sound.Channels;
	Playing->Duration = INDEFINITELY_LOOPING_DURATION; // it is stopped below
	Playing->QueueAudio(Sound.Samples.GetData(), Sound.Samples.Num());
	PlayingPath = Path;
	GEditor->PlayPreviewSound(Playing.Get());
	constexpr float Rest = 0.3f; // until all of it left the computer
	End = FTSTicker::GetCoreTicker().AddTicker(FTickerDelegate::CreateLambda([](float)
	{
		End.Reset();
		Stop();
		return false;
	}), float(Sound.GetLength()) + Rest);
	return true;
}

void BDSMGameSounds::Stop()
{
	if (End.IsValid()) FTSTicker::RemoveTicker(End);
	End.Reset();
	if (Playing && GEditor) GEditor->ResetPreviewAudioComponent();
	Playing.Reset();
	PlayingPath.Reset();
}

bool BDSMGameSounds::IsPlaying(const FString& Path) { return Playing && PlayingPath == Path; }

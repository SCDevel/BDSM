#include "BDSMGameFilesCommandlet.h"

#include "BDSMAssetList.h"
#include "BDSMGameFiles.h"
#include "BDSMGameModels.h"
#include "BDSMGameSounds.h"
#include "Engine/StaticMesh.h"
#include "Engine/Texture2D.h"
#include "HAL/PlatformMemory.h"
#include "Misc/FileHelper.h"
#include "Misc/Parse.h"
#include "PhysicsEngine/BodySetup.h"
#include "StaticMeshResources.h"
#include "UObject/UObjectGlobals.h"

DEFINE_LOG_CATEGORY_STATIC(LogBDSMFiles, Log, All);

// -Every=<n> reads only each nth mesh and texture, -Write=<file> lists what the materials have,
// -OnlyMeshes leaves out materials and textures, -OnlySounds reads nothing else.
int32 UBDSMGameFilesCommandlet::Main(const FString& Params)
{
	int32 Every = 1;
	FString File;
	FParse::Value(*Params, TEXT("Every="), Every);
	FParse::Value(*Params, TEXT("Write="), File);
	const FBDSMAssetList& List = FBDSMAssetList::Get();
	if (List.IsEmpty() || !BDSMGameFiles::CanRead())
	{
		UE_LOG(LogBDSMFiles, Error, TEXT("RESULT: no asset list (%d meshes) or no game in '%s'"), List.Meshes.Num(), *BDSMGameFiles::GetFolder());
		return 1;
	}
	int32 Read = 0, Failed = 0, Different = 0;
	const auto Tidy = [](int32 Count) { if (Count % 200 == 199) CollectGarbage(RF_NoFlags); };
	TMap<FString, int32> Shapes;
	double Started = FPlatformTime::Seconds();
	if (FParse::Param(*Params, TEXT("OnlySounds")))
	{
		int32 Silent = 0;
		double Length = 0;
		for (int32 Index = 0; Index < List.Sounds.Num(); Index += Every)
		{
			const FBDSMSoundInfo& Info = List.Sounds[Index];
			const UClass* Class = BDSMGameFiles::GetClass(Info.Path);
			FBDSMSound Sound;
			if (!Class || !BDSMGameSounds::Read(Info.Path, Sound))
			{
				++Failed;
				UE_LOG(LogBDSMFiles, Display, TEXT("SOUND not read: %s, %s"), *Info.Path, *GetNameSafe(Class));
				continue;
			}
			++Read;
			Length += Sound.GetLength();
			// A cue has another length than the sound that it chose.
			if (Class->GetFName() == TEXT("SoundWave") && FMath::Abs(Sound.GetLength() - Info.Seconds) > 0.05)
			{
				++Different;
				UE_LOG(LogBDSMFiles, Display, TEXT("SOUND of another length: %s has %.2f s, in the list %.2f s"), *Info.Path, Sound.GetLength(), Info.Seconds);
			}
			const TArrayView<const int16> Samples(reinterpret_cast<const int16*>(Sound.Samples.GetData()), Sound.Samples.Num() / 2);
			if (!Samples.ContainsByPredicate([](int16 One) { return FMath::Abs(One) > 30; }))
			{
				++Silent;
				UE_LOG(LogBDSMFiles, Display, TEXT("SOUND is silent: %s"), *Info.Path);
			}
			Tidy(Read);
		}
		UE_LOG(LogBDSMFiles, Display, TEXT("RESULT sounds: %d read, %d not, %d of another length, %d silent, %.0f minutes of sound in %.1f s"), Read, Failed, Different, Silent, Length / 60, FPlatformTime::Seconds() - Started);
		return Failed || Different ? 1 : 0;
	}
	for (int32 Index = 0; Index < List.Meshes.Num(); Index += Every)
	{
		const FBDSMMeshInfo& Info = *List.Meshes[Index];
		const UStaticMesh* Mesh = BDSMGameModels::ReadMesh(Info.Path);
		if (!Mesh)
		{
			++Failed;
			UE_LOG(LogBDSMFiles, Display, TEXT("MESH not read: %s"), *Info.Path);
			continue;
		}
		++Read;
		// The box is that of the original, not of a simpler shape for it.
		const FBox Box = Mesh->GetBoundingBox();
		if (!Box.GetSize().Equals(Info.Size, FMath::Max(1.0, Info.Size.GetMax() * 0.05)))
		{
			++Different;
			UE_LOG(LogBDSMFiles, Display, TEXT("MESH of another size: %s is %s, in the list %s"), *Info.Path, *Box.GetSize().ToString(), *Info.Size.ToString());
		}
		const UBodySetup* Body = Mesh->GetBodySetup();
		const int32 Simple = Body ? Body->AggGeom.GetElementCount() : 0, Exact = Body ? Body->TriMeshGeometries.Num() : 0;
		++Shapes.FindOrAdd(FString::Printf(TEXT("%s, trace %d, simple %d, exact %d"), Info.bSolid ? TEXT("solid") : TEXT("open"), Body ? int32(Body->GetCollisionTraceFlag()) : -1, Simple > 0, Exact > 0));
		if (Info.bSolid && !Simple && !Exact) UE_LOG(LogBDSMFiles, Display, TEXT("MESH without a shape: %s"), *Info.Path);
		Tidy(Read);
	}
	UE_LOG(LogBDSMFiles, Display, TEXT("RESULT meshes: %d read, %d not, %d of another size, %.1f s"), Read, Failed, Different, FPlatformTime::Seconds() - Started);

	for (const TPair<FString, int32>& One : Shapes) UE_LOG(LogBDSMFiles, Display, TEXT("RESULT shapes: %d %s"), One.Value, *One.Key);

	if (FParse::Param(*Params, TEXT("OnlyMeshes"))) return Failed || Different ? 1 : 0;

	Started = FPlatformTime::Seconds();
	int32 Surfaces = 0, NoSurface = 0;
	TSet<FString> Textures;
	TArray<FString> Lines;
	for (int32 Index = 0; Index < List.Materials.Num(); ++Index)
	{
		FBDSMSurface Surface;
		if (BDSMGameModels::ReadSurface(List.Materials[Index], Surface)) ++Surfaces; else { ++NoSurface; UE_LOG(LogBDSMFiles, Display, TEXT("MATERIAL not read: %s"), *List.Materials[Index]); }
		Lines.Add(FString::Printf(TEXT("M\t%s\t%d\t%d\t%s"), *List.Materials[Index], Surface.Blend, Surface.bTwoSided, *FString::Join(Surface.Parents, TEXT(" "))));
		for (const auto& One : Surface.Textures) { Textures.Add(One.Value.Path); Lines.Add(FString::Printf(TEXT("T\t%s\t%s\t%d"), *One.Key, *One.Value.Path, One.Value.Parent)); }
		for (const auto& One : Surface.Numbers) Lines.Add(TEXT("N\t") + One.Key + TEXT("\t") + LexToString(One.Value));
		for (const auto& One : Surface.Colours) Lines.Add(TEXT("C\t") + One.Key + TEXT("\t") + One.Value.ToString());
		Tidy(Surfaces);
	}
	UE_LOG(LogBDSMFiles, Display, TEXT("RESULT materials: %d read, %d not, %d textures, %.1f s"), Surfaces, NoSurface, Textures.Num(), FPlatformTime::Seconds() - Started);

	Started = FPlatformTime::Seconds();
	int32 Pictures = 0, NoPicture = 0;
	int32 Number = 0;
	for (const FString& Path : Textures)
	{
		if (Number++ % Every) continue;
		if (const UTexture2D* Texture = BDSMGameModels::ReadTexture(Path))
		{
			++Pictures;
			Lines.Add(FString::Printf(TEXT("P\t%s\t%d\t%d\t%s\t%d\t%d"), *Path, Texture->GetSizeX(), Texture->GetSizeY(), GetPixelFormatString(Texture->GetPixelFormat()), Texture->SRGB, int32(Texture->CompressionSettings)));
		}
		else if (Path.StartsWith(TEXT("/Game/")))
		{
			++NoPicture;
			Lines.Add(TEXT("P\t") + Path);
		}
		Tidy(Pictures);
	}
	UE_LOG(LogBDSMFiles, Display, TEXT("RESULT textures: %d read, %d not, %.1f s, %.1f GB at most"), Pictures, NoPicture, FPlatformTime::Seconds() - Started, FPlatformMemory::GetStats().PeakUsedPhysical / double(1 << 30));
	if (!File.IsEmpty()) FFileHelper::SaveStringArrayToFile(Lines, *File, FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM);
	return Failed || Different ? 1 : 0;
}

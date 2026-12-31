#include "BDSMGameModels.h"

#include "Animation/AnimBoneCompressionSettings.h"
#include "Animation/AnimCurveCompressionSettings.h"
#include "Animation/AnimSequence.h"
#include "Animation/BlendProfile.h"
#include "Animation/MorphTarget.h"
#include "Animation/Skeleton.h"
#include "AnimationUtils.h"
#include "BDSMGameContent.h"
#include "BDSMGameFiles.h"
#include "ClothingAssetBase.h"
#include "Engine/SkeletalMesh.h"
#include "Engine/SkeletalMeshSocket.h"
#include "Engine/StaticMesh.h"
#include "Engine/Texture2D.h"
#include "Internationalization/Regex.h"
#include "MaterialCachedData.h"
#include "Materials/Material.h"
#include "Materials/MaterialInstanceConstant.h"
#include "Misc/PackageName.h"
#include "PhysicsEngine/BodySetup.h"
#include "Rendering/SkeletalMeshRenderData.h"
#include "SkinnedAssetCompiler.h"
#include "StaticMeshResources.h"
#include "TextureResource.h"
#include "VT/VirtualTextureBuiltData.h"

namespace
{
	// The largest size of a texture in the editor. A level can have hundreds of them.
	constexpr int32 LargestSide = 1024;

	struct FWanted
	{
		FString Path;
		UObject* (*Read)(const FString& Path);
		bool operator==(const FWanted& Other) const { return Path == Other.Path; }
	};

	TMap<FString, TWeakObjectPtr<UObject>> Models; // meshes, characters and animations
	TMap<FString, TWeakObjectPtr<USkeleton>> Skeletons;
	TMap<FString, TWeakObjectPtr<UTexture2D>> Textures;
	TArray<FWanted> Wanted; // the next one is the last
	TSet<FString> Failed;

	UObject* FindMaterial(const FString& Path, const UClass* Class)
	{
		// The slots of a mesh don't say what they want.
		if (Class != UObject::StaticClass() && !Class->IsChildOf<UMaterialInterface>()) return nullptr;
		if (Path.StartsWith(TEXT("/Engine/"))) return LoadObject<UMaterialInterface>(nullptr, *(Path + TEXT(".") + FPackageName::GetShortName(Path)), nullptr, LOAD_Quiet | LOAD_NoWarn);
		if (UBDSMGameMaterial* Known = FBDSMGameContent::FindMaterial(Path)) return Known;
		const UClass* Own = Path.StartsWith(TEXT("/Game/")) ? BDSMGameFiles::GetClass(Path) : nullptr;
		return Own && Own->IsChildOf<UMaterialInterface>() ? FBDSMGameContent::AddMaterial(Path) : nullptr;
	}

	UObject* FindNothing(const FString&, const UClass*) { return nullptr; }

	template <class T> void RemoveEmpty(TArray<T>& List) { List.RemoveAll([](const T& One) { return One == nullptr; }); }

	// Characters and animations only fit together if they have the same one.
	USkeleton* GetSkeleton(const FString& Path)
	{
		if (const TWeakObjectPtr<USkeleton>* Found = Skeletons.Find(Path)) if (Found->IsValid()) return Found->Get();
		USkeleton* Skeleton = Path.StartsWith(TEXT("/Engine/")) ? LoadObject<USkeleton>(nullptr, *(Path + TEXT(".") + FPackageName::GetShortName(Path)), nullptr, LOAD_Quiet | LOAD_NoWarn)
			: BDSMGameFiles::Read<USkeleton>(Path, &FindNothing);
		if (!Skeleton || !Skeleton->GetGuid().IsValid()) return nullptr;
		if (!Path.StartsWith(TEXT("/Engine/")))
		{
			RemoveEmpty(Skeleton->Sockets);
			RemoveEmpty(Skeleton->BlendProfiles);
			Skeleton->PostLoad();
		}
		Skeletons.Add(Path, Skeleton);
		return Skeleton;
	}

	UObject* FindForCharacter(const FString& Path, const UClass* Class) { return Class->IsChildOf<USkeleton>() ? GetSkeleton(Path) : FindMaterial(Path, Class); }

	UObject* FindForAnimation(const FString& Path, const UClass* Class)
	{
		if (Class->IsChildOf<USkeleton>()) return GetSkeleton(Path);
		// How its data is packed. Unreal needs these at once, and has the ones that the game uses.
		const bool bBones = Class->IsChildOf<UAnimBoneCompressionSettings>();
		if (!bBones && !Class->IsChildOf<UAnimCurveCompressionSettings>()) return nullptr;
		UObject* Own = Path.StartsWith(TEXT("/Game/")) ? nullptr : StaticLoadObject(const_cast<UClass*>(Class), nullptr, *(Path + TEXT(".") + FPackageName::GetShortName(Path)), nullptr, LOAD_Quiet | LOAD_NoWarn);
		if (Own) return Own;
		if (bBones) return FAnimationUtils::GetDefaultAnimationBoneCompressionSettings();
		return FAnimationUtils::GetDefaultAnimationCurveCompressionSettings();
	}

	template <class T> T* GetOrAsk(const FString& Path, UObject* (*Read)(const FString&))
	{
		if (Path.IsEmpty() || !BDSMGameFiles::CanRead()) return nullptr;
		if (const TWeakObjectPtr<UObject>* Found = Models.Find(Path)) if (T* Model = Cast<T>(Found->Get())) return Model;
		if (!Failed.Contains(Path)) Wanted.AddUnique({ Path, Read });
		return nullptr;
	}
}

UStaticMesh* BDSMGameModels::ReadMesh(const FString& Path)
{
	UStaticMesh* Mesh = BDSMGameFiles::Read<UStaticMesh>(Path, &FindMaterial);
	if (!Mesh || !Mesh->GetRenderData() || Mesh->GetRenderData()->LODResources.IsEmpty()) return nullptr;
	Mesh->PostLoad();
	return Mesh;
}

USkeletalMesh* BDSMGameModels::ReadCharacter(const FString& Path)
{
	USkeletalMesh* Mesh = BDSMGameFiles::Read<USkeletalMesh>(Path, &FindForCharacter);
	const FSkeletalMeshRenderData* Data = Mesh ? Mesh->GetResourceForRendering() : nullptr;
	if (!Data || Data->LODRenderData.IsEmpty() || !Mesh->GetSkeleton()) return nullptr;
	// Moving cloth and changing faces are not shown.
	Mesh->GetMeshClothingAssets().Reset();
	Mesh->GetMorphTargets().Reset();
	RemoveEmpty(Mesh->GetMeshOnlySocketList());
	Mesh->PostLoad();
	FSkinnedAssetCompilingManager::Get().FinishCompilation({ Mesh });
	return Mesh;
}

UAnimSequence* BDSMGameModels::ReadAnimation(const FString& Path)
{
	UAnimSequence* Animation = BDSMGameFiles::Read<UAnimSequence>(Path, &FindForAnimation);
	if (!Animation || !Animation->GetSkeleton() || !Animation->IsCompressedDataValid()) return nullptr;
	// Sounds and effects of the game, which are not here.
	Animation->Notifies.Reset();
	Animation->PostLoad();
	return Animation;
}

UStaticMesh* BDSMGameModels::Get(const FString& Path) { return GetOrAsk<UStaticMesh>(Path, [](const FString& One) -> UObject* { return ReadMesh(One); }); }
USkeletalMesh* BDSMGameModels::GetCharacter(const FString& Path) { return GetOrAsk<USkeletalMesh>(Path, [](const FString& One) -> UObject* { return ReadCharacter(One); }); }
UAnimSequence* BDSMGameModels::GetAnimation(const FString& Path) { return GetOrAsk<UAnimSequence>(Path, [](const FString& One) -> UObject* { return ReadAnimation(One); }); }

TArray<FString> BDSMGameModels::ReadNext(double Seconds)
{
	TArray<FString> New;
	const double End = FPlatformTime::Seconds() + Seconds;
	while (!Wanted.IsEmpty() && FPlatformTime::Seconds() < End)
	{
		const FWanted Next = Wanted.Pop(EAllowShrinking::No);
		if (UObject* Model = Next.Read(Next.Path))
		{
			Models.Add(Next.Path, Model);
			New.Add(Next.Path);
		}
		else Failed.Add(Next.Path);
	}
	return New;
}

bool BDSMGameModels::ReadSurface(const FString& Path, FBDSMSurface& Surface)
{
	FString Next = Path;
	bool bFirst = true;
	while (!Next.IsEmpty() && Surface.Parents.Num() < 10)
	{
		// The objects that a material refers to are only needed by name.
		TMap<const UObject*, FString> Names;
		const auto Name = [&Names](const FString& Of, const UClass* Class) -> UObject*
		{
			UObject* Object = nullptr;
			if (Class->IsChildOf<UTexture>()) Object = NewObject<UTexture2D>(GetTransientPackage());
			else if (Class->IsChildOf<UMaterialInterface>()) Object = NewObject<UMaterialInstanceConstant>(GetTransientPackage());
			if (Object) Names.Add(Object, Of);
			return Object;
		};
		FMaterialCachedExpressionData Cached;
		BDSMGameFiles::FOptions Options;
		Options.bOnlyProperties = true;
		Options.After = [&Cached](UObject*, FArchive& From)
		{
			bool bSaved = false;
			From << bSaved;
			if (bSaved) FMaterialCachedExpressionData::StaticStruct()->SerializeTaggedProperties(From, reinterpret_cast<uint8*>(&Cached), FMaterialCachedExpressionData::StaticStruct(), nullptr);
		};
		UMaterialInterface* Material = BDSMGameFiles::Read<UMaterialInterface>(Next, Name, Options);
		Surface.Parents.Add(Next);
		Next.Reset();
		if (Material)
		{
			// What the material itself says counts more than what its parents say.
			const auto AddTexture = [&Surface](const FName Parameter, const FString& Of) { if (!Of.IsEmpty() && !Surface.Textures.Contains(Parameter.ToString())) Surface.Textures.Add(Parameter.ToString(), { Of, Surface.Parents.Num() - 1 }); };
			const auto AddNumber = [&Surface](const FName Parameter, float Value) { if (!Surface.Numbers.Contains(Parameter.ToString())) Surface.Numbers.Add(Parameter.ToString(), Value); };
			const auto AddColour = [&Surface](const FName Parameter, const FLinearColor& Value) { if (!Surface.Colours.Contains(Parameter.ToString())) Surface.Colours.Add(Parameter.ToString(), Value); };
			if (const UMaterialInstance* Instance = Cast<UMaterialInstance>(Material))
			{
				for (const FTextureParameterValue& One : Instance->TextureParameterValues) AddTexture(One.ParameterInfo.Name, Names.FindRef(One.ParameterValue.Get()));
				for (const FScalarParameterValue& One : Instance->ScalarParameterValues) AddNumber(One.ParameterInfo.Name, One.ParameterValue);
				for (const FVectorParameterValue& One : Instance->VectorParameterValues) AddColour(One.ParameterInfo.Name, One.ParameterValue);
				if (bFirst && Instance->BasePropertyOverrides.bOverride_BlendMode) Surface.Blend = Instance->BasePropertyOverrides.BlendMode;
				Next = Names.FindRef(Instance->Parent.Get());
			}
			const auto Each = [&Cached](EMaterialParameterType Type, int32 Count, TFunctionRef<void(FName, int32)> Add)
			{
				int32 Index = 0;
				for (const FMaterialParameterInfo& Info : Cached.RuntimeEntries[int32(Type)].ParameterInfoSet)
				{
					if (Index < Count) Add(Info.Name, Index);
					++Index;
				}
			};
			Each(EMaterialParameterType::Texture, Cached.TextureValues.Num(), [&](FName Parameter, int32 Index) { AddTexture(Parameter, Cached.TextureValues[Index].ToSoftObjectPath().GetLongPackageName()); });
			Each(EMaterialParameterType::Scalar, Cached.ScalarValues.Num(), [&](FName Parameter, int32 Index) { AddNumber(Parameter, Cached.ScalarValues[Index]); });
			Each(EMaterialParameterType::Vector, Cached.VectorValues.Num(), [&](FName Parameter, int32 Index) { AddColour(Parameter, Cached.VectorValues[Index]); });
			if (Surface.Textures.IsEmpty())
			{
				// Textures that the material uses without a parameter.
				for (const TObjectPtr<UObject>& One : Cached.ReferencedTextures) if (const FString* Of = Names.Find(One.Get())) AddTexture(*FPackageName::GetShortName(*Of), *Of);
			}
			if (const UMaterial* Own = Cast<UMaterial>(Material))
			{
				if (Surface.Blend == 0) Surface.Blend = Own->BlendMode;
				Surface.bTwoSided |= Own->TwoSided;
			}
			// Nothing should meet these unfinished materials.
			Material->MarkAsGarbage();
		}
		for (const TPair<const UObject*, FString>& One : Names) const_cast<UObject*>(One.Key)->MarkAsGarbage();
		if (bFirst && !Material) return false;
		bFirst = false;
	}
	return true;
}

// Most of the game's textures are cut into tiles, of which the game only loads those that are seen. This puts the
// tiles of the wanted sizes together again. The first layer is the texture.
static FTexturePlatformData* Join(const FVirtualTextureBuiltData& From, const TMap<const FBulkData*, BDSMGameFiles::FPart>& LeftOut)
{
	const EPixelFormat Format = From.LayerTypes[0];
	const FPixelFormatInfo& Info = GPixelFormats[Format];
	const uint32 Block = FMath::Max(Info.BlockSizeX, 1);
	if (Info.BlockSizeX != Info.BlockSizeY || Info.BlockBytes <= 0 || From.TileDataOffsetPerLayer.IsEmpty() || From.TileSize % Block || From.TileBorderSize % Block) return nullptr;
	const uint32 Inside = From.TileSize / Block, Border = From.TileBorderSize / Block, Full = Inside + 2 * Border;
	const int64 TileBytes = From.TileDataOffsetPerLayer.Last(), Used = int64(Full) * Full * Info.BlockBytes;
	if (Used > TileBytes) return nullptr;

	TUniquePtr<FTexturePlatformData> Joined = MakeUnique<FTexturePlatformData>();
	Joined->PixelFormat = Format;
	Joined->SetNumSlices(1);
	for (uint32 Level = 0; Level < From.NumMips; ++Level)
	{
		uint32 Width = From.Width >> Level, Height = From.Height >> Level;
		if (FMath::Max(Width, Height) > uint32(LargestSide) && Level + 1 < From.NumMips) continue;
		if (Width % Block || Height % Block || !Width || !Height)
		{
			// Only possible as the first of all sizes, and then the only one.
			if (!Joined->Mips.IsEmpty()) break;
			Width = FMath::Max(Width / Block, 1u) * Block;
			Height = FMath::Max(Height / Block, 1u) * Block;
		}
		if (!From.TileOffsetData.IsValidIndex(Level) || !From.ChunkIndexPerMip.IsValidIndex(Level) || !From.BaseOffsetPerMip.IsValidIndex(Level) || !From.Chunks.IsValidIndex(From.ChunkIndexPerMip[Level])) return nullptr;
		const FVirtualTextureTileOffsetData& Tiles = From.TileOffsetData[Level];
		const FVirtualTextureDataChunk& Chunk = From.Chunks[From.ChunkIndexPerMip[Level]];
		if (Tiles.Addresses.IsEmpty() || Chunk.CodecType[0] != EVirtualTextureCodec::RawGPU) break;

		uint32 Count = 0; // tiles that have data; they are stored one after the other
		for (int32 Index = 0; Index < Tiles.Addresses.Num(); ++Index)
			if (Tiles.Offsets[Index] != ~0u) Count = FMath::Max(Count, Tiles.Offsets[Index] + (Index + 1 < Tiles.Addresses.Num() ? Tiles.Addresses[Index + 1] : Tiles.MaxAddress) - Tiles.Addresses[Index]);
		const int64 Base = From.BaseOffsetPerMip[Level];
		const int64 Size = FMath::Min<int64>(Count * TileBytes, int64(Chunk.SizeInBytes) - Base);
		if (Size <= 0) break;
		FIoBuffer Data;
		if (const BDSMGameFiles::FPart* Part = LeftOut.Find(&Chunk.BulkData)) Data = BDSMGameFiles::ReadPiece(*Part, Base, Size);
		else if (Base + Size <= Chunk.BulkData.GetBulkDataSize())
		{
			Data = FIoBuffer(FIoBuffer::Clone, static_cast<const uint8*>(Chunk.BulkData.LockReadOnly()) + Base, Size);
			Chunk.BulkData.Unlock();
		}
		if (int64(Data.DataSize()) != Size) return nullptr;

		const uint32 Columns = Width / Block, Rows = Height / Block;
		FTexture2DMipMap* Mip = new FTexture2DMipMap(Width, Height);
		Joined->Mips.Add(Mip);
		Mip->BulkData.Lock(LOCK_READ_WRITE);
		uint8* To = static_cast<uint8*>(Mip->BulkData.Realloc(int64(Columns) * Rows * Info.BlockBytes));
		FMemory::Memzero(To, int64(Columns) * Rows * Info.BlockBytes);
		for (uint32 TileY = 0; TileY * Inside < Rows; ++TileY)
			for (uint32 TileX = 0; TileX * Inside < Columns; ++TileX)
			{
				const uint32 Address = FMath::MortonCode2(TileX) | (FMath::MortonCode2(TileY) << 1);
				const int32 Range = Algo::UpperBound(Tiles.Addresses, Address) - 1;
				if (Range < 0 || Tiles.Offsets[Range] == ~0u) continue;
				const int64 Start = (Tiles.Offsets[Range] + Address - Tiles.Addresses[Range]) * TileBytes;
				if (Start + Used > Size) continue;
				const uint32 Wide = FMath::Min(Inside, Columns - TileX * Inside), High = FMath::Min(Inside, Rows - TileY * Inside);
				for (uint32 Row = 0; Row < High; ++Row)
					FMemory::Memcpy(To + (int64(TileY * Inside + Row) * Columns + TileX * Inside) * Info.BlockBytes,
						Data.Data() + Start + (int64(Border + Row) * Full + Border) * Info.BlockBytes, Wide * Info.BlockBytes);
			}
		Mip->BulkData.Unlock();
	}
	if (Joined->Mips.IsEmpty()) return nullptr;
	Joined->SizeX = Joined->Mips[0].SizeX;
	Joined->SizeY = Joined->Mips[0].SizeY;
	return Joined.Release();
}

UTexture2D* BDSMGameModels::ReadTexture(const FString& Path)
{
	TMap<const FBulkData*, BDSMGameFiles::FPart> LeftOut;
	BDSMGameFiles::FOptions Options;
	Options.LargestBulk = 2 << 20;
	Options.LeftOut = &LeftOut;
	UTexture2D* Texture = BDSMGameFiles::Read<UTexture2D>(Path, [](const FString&, const UClass*) -> UObject* { return nullptr; }, Options);
	FTexturePlatformData* Data = Texture ? Texture->GetPlatformData() : nullptr;
	if (!Data) return nullptr;
	if (Data->VTData)
	{
		Data = Join(*Data->VTData, LeftOut);
		if (!Data) return nullptr;
		Texture->SetPlatformData(Data);
	}
	else
	{
		int32 First = 0;
		while (Data->Mips.IsValidIndex(First) && (LeftOut.Contains(&Data->Mips[First].BulkData)
			|| (FMath::Max(Data->Mips[First].SizeX, Data->Mips[First].SizeY) > LargestSide && First + 1 < Data->Mips.Num()))) ++First;
		if (!Data->Mips.IsValidIndex(First) || Data->Mips[First].BulkData.GetBulkDataSize() <= 0) return nullptr;
		Data->Mips.RemoveAt(0, First);
		Data->SizeX = Data->Mips[0].SizeX;
		Data->SizeY = Data->Mips[0].SizeY;
		Data->OptData.NumMipsInTail = 0;
	}
	Texture->VirtualTextureStreaming = false;
	Texture->NeverStream = true;
	Texture->LODBias = 0;
	Texture->UpdateResource();
	return Texture;
}

namespace
{
	bool Matches(const FRegexPattern& Pattern, const FString& Text) { return FRegexMatcher(Pattern, Text).FindNext(); }

	// The game's materials come from many makers, who all name their textures in their own way. Points for the name
	// of the parameter and of the texture; what the material itself chose counts more than what its parents chose.
	FString Choose(const FBDSMSurface& Surface, const FRegexPattern& Parameter, const FRegexPattern& Texture, const FRegexPattern& Wrong)
	{
		// Grey squares and the like, for materials that don't have their own.
		static const FRegexPattern Placeholder(TEXT("(?i)^(PHS_|Default)"));
		FString Best;
		float Most = 0;
		for (const auto& One : Surface.Textures)
		{
			const FString Name = FPackageName::GetShortName(One.Value.Path);
			if (!One.Value.Path.StartsWith(TEXT("/Game/")) || Matches(Placeholder, Name)) continue;
			const float Points = 4 * Matches(Parameter, One.Key) + 3 * Matches(Texture, Name) - 3 * Matches(Wrong, One.Key);
			// Far parents still count a little if nothing else fits.
			const float Total = Points > 0 ? FMath::Max(Points - 1.5f * One.Value.Parent, 0.01f * Points) : 0;
			if (Total <= Most) continue;
			Most = Total;
			Best = One.Value.Path;
		}
		return Best;
	}

	UTexture2D* GetTexture(const FString& Path)
	{
		if (Path.IsEmpty()) return nullptr;
		if (const TWeakObjectPtr<UTexture2D>* Found = Textures.Find(Path)) if (Found->IsValid()) return Found->Get();
		UTexture2D* Texture = BDSMGameModels::ReadTexture(Path);
		Textures.Add(Path, Texture);
		return Texture;
	}
}

bool BDSMGameModels::GetLook(const FString& Path, FBDSMLook& Look)
{
	static const FRegexPattern Colour(TEXT("(?i)albedo|base ?_?colou?r|diffuse|^bc$|^d$|^dif|_dif|colou?r ?(map|tex)|^colou?r$|^texture$|^tex$"));
	static const FRegexPattern ColourFile(TEXT("(?i)[_-](d|bc|b|a|alb|albedo|dif|diff|diffuse|basecolou?r|base_colou?r|colou?r|col|c)(_?[0-9]*k?|_?[0-9]+)?$|albedo|basecolor|base_color|diffuse"));
	static const FRegexPattern NotColour(TEXT("(?i)mask|dust|detail|top_?layer|^l[0-9]|layer ?[2-9]|macro|damage|noise|normal|rough|emis|dirt|rust|moss|snow|blood|decal|crack|nonvt|opacity|pattern|orm$|height|imperf"));
	static const FRegexPattern Normal(TEXT("(?i)^norm|normal ?map|_normal$|^nrm|_nrm|^n$"));
	static const FRegexPattern NormalFile(TEXT("(?i)[_-](n|nrm|nor|norm)(_?[0-9]*k?|_?[0-9]+)?$|normal"));
	static const FRegexPattern NotNormal(TEXT("(?i)detail|top_?layer|^l[0-9]|layer|macro|damage|noise|rust|decal|nonvt|dust|micro|blood|crack|hero"));
	static const FRegexPattern Mask(TEXT("(?i)^(opacity|alpha) ?_?(mask|map|tex|texture)?$"));
	static const FRegexPattern MaskFile(TEXT("(?i)[_-](opacity|alpha|opacitymask)$"));
	static const FRegexPattern Tint(TEXT("(?i)^(albedo|diffuse|base ?colou?r|colou?r)?[ _]?tint$"));
	static const FRegexPattern Plain(TEXT("(?i)^(albedo|diffuse|base)?[ _]?colou?r$"));
	static const FRegexPattern Tiling(TEXT("(?i)^(global ?|uv ?)?(til(e|ing)|(uv |texture ?)?scale)[ _]?([xyuv])?$"));

	FBDSMSurface Surface;
	if (!BDSMGameFiles::CanRead() || !ReadSurface(Path, Surface)) return false;
	Look = FBDSMLook();
	Look.Colour = GetTexture(Choose(Surface, Colour, ColourFile, NotColour));
	Look.Normal = GetTexture(Choose(Surface, Normal, NormalFile, NotNormal));
	if (Look.Normal && Look.Normal->CompressionSettings != TC_Normalmap) Look.Normal = nullptr;
	const FLinearColor* Chosen = nullptr;
	for (const auto& One : Surface.Colours) if (!Chosen && Matches(Tint, One.Key)) Chosen = &One.Value;
	// Many materials have a grey that they only use if they have no texture.
	const FLinearColor Unused(0.5f, 0.5f, 0.5f);
	for (const auto& One : Surface.Colours) if (!Chosen && Matches(Plain, One.Key) && (!Look.Colour || !One.Value.Equals(Unused, 0.01f))) Chosen = &One.Value;
	if (Chosen) Look.Tint = FLinearColor(Chosen->R, Chosen->G, Chosen->B);
	for (const auto& One : Surface.Numbers)
	{
		FRegexMatcher Matcher(Tiling, One.Key);
		if (!Matcher.FindNext() || One.Value <= 0) continue;
		const FString Way = Matcher.GetCaptureGroup(4).ToLower();
		if (Way != TEXT("y") && Way != TEXT("v")) Look.Tiling.X = One.Value;
		if (Way != TEXT("x") && Way != TEXT("u")) Look.Tiling.Y = One.Value;
	}
	if (Surface.Blend != BLEND_Opaque)
	{
		Look.Mask = GetTexture(Choose(Surface, Mask, MaskFile, NotNormal));
		const EPixelFormat Format = Look.Colour ? Look.Colour->GetPixelFormat() : PF_Unknown;
		const bool bAlpha = Format == PF_DXT5 || Format == PF_DXT3 || Format == PF_BC7 || Format == PF_B8G8R8A8;
		Look.Kind = Look.Mask || bAlpha || Surface.Blend == BLEND_Masked ? FBDSMLook::CutOut : FBDSMLook::Glass;
	}
	return Look.Colour || Chosen || Look.Kind == FBDSMLook::Glass;
}

void BDSMGameModels::Close()
{
	Models.Reset();
	Skeletons.Reset();
	Textures.Reset();
	Wanted.Reset();
	Failed.Reset();
	BDSMGameFiles::Close();
}

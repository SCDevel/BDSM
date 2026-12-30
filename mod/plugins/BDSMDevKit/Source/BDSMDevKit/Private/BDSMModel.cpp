// Writes map.glb with Unreal's own glTF exporter.

#include "BDSMGameContent.h"
#include "BDSMMap.h"
#include "BDSMMapLibrary.h"
#include "Builders/GLTFContainerBuilder.h"
#include "Components/SplineMeshComponent.h"
#include "Components/StaticMeshComponent.h"
#include "Dom/JsonObject.h"
#include "HAL/FileManager.h"
#include "IImageWrapper.h"
#include "IImageWrapperModule.h"
#include "ImageCore.h"
#include "LandscapeComponent.h"
#include "Misc/FileHelper.h"
#include "Modules/ModuleManager.h"
#include "Options/GLTFExportOptions.h"
#include "Policies/CondensedJsonPrintPolicy.h"
#include "Serialization/JsonReader.h"
#include "Serialization/JsonSerializer.h"
#include "Serialization/MemoryWriter.h"
#include "Utilities/GLTFCoreUtilities.h"

namespace
{
	constexpr int32 HeaderSize = 12, ChunkHeaderSize = 8;
	constexpr int64 MaxBytes = 512ll * 1024 * 1024;

	// Bodycam's importer keeps only the red part of an image that is grey everywhere, and the game
	// then shows it in red. One pixel with a trace of blue prevents that.
	bool ColourGreyImage(TArray64<uint8>& Bytes)
	{
		IImageWrapperModule& Images = FModuleManager::LoadModuleChecked<IImageWrapperModule>(TEXT("ImageWrapper"));
		FImage Image;
		if (!Images.DecompressImage(Bytes.GetData(), Bytes.Num(), Image)) return false;
		Image.ChangeFormat(ERawImageFormat::BGRA8, Image.GammaSpace);
		const TArrayView64<FColor> Pixels = Image.AsBGRA8();
		for (const FColor& Pixel : Pixels) if (Pixel.R != Pixel.G || Pixel.G != Pixel.B || Pixel.A != 255) return false;
		if (Pixels.IsEmpty()) return false;
		Pixels[0].B += Pixels[0].B == 255 ? -1 : 1;
		return Images.CompressImage(Bytes, EImageFormat::PNG, Image);
	}

	void AddNumber(TArray64<uint8>& Bytes, uint32 Value)
	{
		for (int32 Shift = 0; Shift < 32; Shift += 8) Bytes.Add(uint8(Value >> Shift));
	}
	uint32 ReadNumber(const TArray64<uint8>& Bytes, int64 At)
	{
		return Bytes[At] | Bytes[At + 1] << 8 | Bytes[At + 2] << 16 | uint32(Bytes[At + 3]) << 24;
	}
	void Fill(TArray64<uint8>& Bytes, uint8 With) { while (Bytes.Num() % 4) Bytes.Add(With); }

	// Goes through the images of a finished file. Returns false if the file isn't as expected.
	bool RepairImages(TArray64<uint8>& File)
	{
		if (File.Num() < HeaderSize + ChunkHeaderSize) return false;
		const int64 JsonSize = ReadNumber(File, HeaderSize), DataStart = HeaderSize + ChunkHeaderSize + JsonSize + ChunkHeaderSize;
		if (DataStart > File.Num()) return false;
		const FUTF8ToTCHAR Text(reinterpret_cast<const ANSICHAR*>(File.GetData() + HeaderSize + ChunkHeaderSize), JsonSize);
		TSharedPtr<FJsonObject> Root;
		if (!FJsonSerializer::Deserialize(TJsonReaderFactory<>::Create(FString(Text.Length(), Text.Get())), Root) || !Root) return false;
		const TArray<TSharedPtr<FJsonValue>>* Images = nullptr;
		if (!Root->TryGetArrayField(TEXT("images"), Images)) return true;
		TSet<int32> ImageViews;
		for (const TSharedPtr<FJsonValue>& Image : *Images)
		{
			int32 View;
			if (Image->AsObject()->TryGetNumberField(TEXT("bufferView"), View)) ImageViews.Add(View);
		}

		TArray64<uint8> Data;
		const TArray<TSharedPtr<FJsonValue>>& Views = Root->GetArrayField(TEXT("bufferViews"));
		for (int32 Index = 0; Index < Views.Num(); ++Index)
		{
			const TSharedPtr<FJsonObject> View = Views[Index]->AsObject();
			int64 From = 0, Size = 0;
			View->TryGetNumberField(TEXT("byteOffset"), From);
			if (!View->TryGetNumberField(TEXT("byteLength"), Size) || From < 0 || Size < 0 || DataStart + From + Size > File.Num()) return false;
			TArray64<uint8> Part(File.GetData() + DataStart + From, Size);
			if (ImageViews.Contains(Index)) ColourGreyImage(Part);
			Fill(Data, 0);
			View->SetNumberField(TEXT("byteOffset"), Data.Num());
			View->SetNumberField(TEXT("byteLength"), Part.Num());
			Data.Append(Part);
		}
		Fill(Data, 0);
		Root->GetArrayField(TEXT("buffers"))[0]->AsObject()->SetNumberField(TEXT("byteLength"), Data.Num());

		FString NewText;
		if (!FJsonSerializer::Serialize(Root.ToSharedRef(), TJsonWriterFactory<TCHAR, TCondensedJsonPrintPolicy<TCHAR>>::Create(&NewText))) return false;
		const FTCHARToUTF8 Encoded(*NewText);
		TArray64<uint8> Json(reinterpret_cast<const uint8*>(Encoded.Get()), Encoded.Length());
		Fill(Json, ' ');
		TArray64<uint8> Result;
		AddNumber(Result, 0x46546C67); // glTF
		AddNumber(Result, 2);
		AddNumber(Result, HeaderSize + 2 * ChunkHeaderSize + Json.Num() + Data.Num());
		AddNumber(Result, Json.Num());
		AddNumber(Result, 0x4E4F534A); // JSON
		Result.Append(Json);
		AddNumber(Result, Data.Num());
		AddNumber(Result, 0x004E4942); // BIN
		Result.Append(Data);
		File = MoveTemp(Result);
		return true;
	}

	// Plain glTF 2.0: Bodycam refuses files that need extensions.
	UGLTFExportOptions* MakeOptions()
	{
		UGLTFExportOptions* Options = NewObject<UGLTFExportOptions>();
		Options->ResetToDefault();
		Options->bExportUnlitMaterials = false;
		Options->bExportClearCoatMaterials = false;
		Options->bExportClothMaterials = false;
		Options->bExportThinTranslucentMaterials = false;
		Options->bExportSpecularGlossinessMaterials = false;
		Options->bExportEmissiveStrength = false;
		Options->bExportVertexColors = false;
		Options->bExportVertexSkinWeights = false;
		Options->bUseMeshQuantization = false;
		Options->bExportMorphTargets = false;
		Options->bExportLevelSequences = false;
		Options->bExportAnimationSequences = false;
		Options->bExportTextureTransforms = false;
		Options->bExportLightmaps = false;
		Options->bExportLights = false;
		Options->bExportCameras = false;
		Options->bExportHiddenInGame = true; // some of these are walls that can't be seen
		Options->ExportMaterialVariants = EGLTFMaterialVariantMode::None;
		Options->TextureImageFormat = EGLTFTextureImageFormat::PNG;
		return Options;
	}
}

bool FBDSMMap::WriteModel(const FString& File, TArray<FBDSMProblem>& Problems) const
{
	IFileManager::Get().Delete(*File, false, true, true);
	if (Pieces.IsEmpty()) return true;

	// The game puts its own materials there.
	TArray<UBDSMGameMaterial*> Replaced;
	for (const FBDSMPiece& Piece : Pieces)
		for (int32 Index = 0; Index < Piece.Component->GetNumMaterials(); ++Index)
			if (const UBDSMGameMaterial* Own = FBDSMGameContent::FindGameMaterial(Piece.Component->GetMaterial(Index))) Replaced.AddUnique(const_cast<UBDSMGameMaterial*>(Own));
	const FBDSMGameContent::FPlain Plain(Replaced);

	const UGLTFExportOptions* Options = MakeOptions();
	FGLTFContainerBuilder Builder(TEXT("map.glb"), Options);
	FGLTFJsonScene* Scene = Builder.AddScene();
	Builder.DefaultScene = Scene;
	for (const FBDSMPiece& Piece : Pieces)
	{
		FGLTFJsonMesh* Mesh = nullptr;
		if (const ULandscapeComponent* Land = Cast<ULandscapeComponent>(Piece.Component)) Mesh = Builder.AddUniqueMesh(Land);
		else if (const USplineMeshComponent* Spline = Cast<USplineMeshComponent>(Piece.Component)) Mesh = Builder.AddUniqueMesh(Spline);
		else if (const UStaticMeshComponent* Static = Cast<UStaticMeshComponent>(Piece.Component)) Mesh = Builder.AddUniqueMesh(Static);
		if (!Mesh)
		{
			Problems.Add({ false, TEXT("could not be exported"), Piece.Component->GetOwner() });
			continue;
		}
		const FTransform3f Transform(Piece.Transform);
		FGLTFJsonNode* Node = Builder.AddNode();
		Node->Name = Piece.Name;
		Node->Mesh = Mesh;
		Node->Translation = FGLTFCoreUtilities::ConvertPosition(Transform.GetTranslation(), Options->ExportUniformScale);
		Node->Rotation = FGLTFCoreUtilities::ConvertRotation(Transform.GetRotation());
		Node->Scale = FGLTFCoreUtilities::ConvertScale(Transform.GetScale3D());
		Scene->Nodes.Add(Node);
	}
	Builder.ProcessSlowTasks();
	TArray64<uint8> Bytes;
	FMemoryWriter64 Archive(Bytes);
	const bool bWritten = Builder.WriteInternalArchive(Archive);
	for (const FString& Text : Builder.GetLoggedWarnings()) Problems.Add({ false, Text, nullptr });
	for (const FString& Text : Builder.GetLoggedErrors()) Problems.Add({ true, Text, nullptr });
	if (!bWritten || !RepairImages(Bytes))
	{
		Problems.Add({ true, TEXT("Unreal's glTF exporter could not write the meshes"), nullptr });
		return false;
	}
	if (Bytes.Num() > MaxBytes)
	{
		Problems.Add({ true, FString::Printf(TEXT("map.glb would have %lld MB; up to 512 work. Use smaller textures."), Bytes.Num() / 1048576), nullptr });
		return false;
	}
	return FFileHelper::SaveArrayToFile(Bytes, *File);
}

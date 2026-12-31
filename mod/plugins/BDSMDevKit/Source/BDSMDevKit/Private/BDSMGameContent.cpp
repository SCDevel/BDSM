#include "BDSMGameContent.h"

#include "AssetRegistry/AssetRegistryModule.h"
#include "BDSMActors.h"
#include "BDSMAssetDefinitions.h"
#include "BDSMAssetList.h"
#include "BDSMGameModels.h"
#include "BDSMGameSounds.h"
#include "CanvasItem.h"
#include "CanvasTypes.h"
#include "Editor.h"
#include "Engine/StaticMesh.h"
#include "Components/MeshComponent.h"
#include "Containers/Ticker.h"
#include "Engine/Texture2D.h"
#include "Framework/Notifications/NotificationManager.h"
#include "EngineUtils.h"
#include "HAL/FileManager.h"
#include "ImageUtils.h"
#include "MaterialEditingLibrary.h"
#include "MaterialShared.h"
#include "Materials/Material.h"
#include "Materials/MaterialExpressionConstant3Vector.h"
#include "Materials/MaterialExpressionCustom.h"
#include "Materials/MaterialExpressionScalarParameter.h"
#include "Materials/MaterialExpressionTextureCoordinate.h"
#include "Materials/MaterialExpressionTextureSampleParameter2D.h"
#include "Materials/MaterialExpressionVectorParameter.h"
#include "MeshDescription.h"
#include "Misc/FileHelper.h"
#include "Misc/PackageName.h"
#include "Misc/Paths.h"
#include "StaticMeshAttributes.h"
#include "Styling/AppStyle.h"
#include "ThumbnailRendering/ThumbnailManager.h"
#include "UObject/Package.h"
#include "UObject/StrongObjectPtr.h"
#include "Widgets/Images/SImage.h"
#include "Widgets/Notifications/SNotificationList.h"

namespace
{
	const FString Root = TEXT("/Bodycam/");
	const FName PreviewName(TEXT("Preview"));

	// How the pictures are divided, as the game writes them: a square with the object as it is. Next to
	// it, a mesh has its front, side and top above their shapes, and a material has its surface.
	// These are the proportions; the pictures can have any size.
	constexpr int32 SquareSize = 2, SideSize = 1, MeshWidth = SquareSize + 3 * SideSize;

	constexpr int32 MostPictures = 300;
	struct FPicture
	{
		TStrongObjectPtr<UTexture2D> Texture;
		FDateTime Time;
		bool bShape = false;
		double Used = 0;
	};
	TMap<FString, FPicture> Pictures;
	TMap<FString, UObject*> Known; // by the path in the game; they stay until the editor closes
	TStrongObjectPtr<UStaticMesh> PreviewBox;
	TStrongObjectPtr<UMaterial> PreviewMaterial, SurfaceMaterial, PlainMaterial, LookMaterials[FBDSMLook::Count];
	TSet<UBDSMGameMaterial*> InUse; // by the open level, and shown with their pictures
	TArray<UBDSMGameMaterial*> ToShow; // those of them that wait for it
	struct FLook
	{
		UBDSMGameMaterial* Material = nullptr;
		bool bFound = false;
		FBDSMLook Look;
		TArray<TStrongObjectPtr<UTexture2D>> Textures; // so that they still exist when they are needed
	};
	TArray<FLook> Looks; // read, but not shown yet
	FTSTicker::FDelegateHandle Ticker;
	int64 LogRead = -1; // how much of the list of finished pictures is known
	FString LogOf;

	template <class T> T* AddAsset(const FString& Path)
	{
		// /Game/Folder/SM_Chair is shown as /Bodycam/Folder/SM_Chair.
		UPackage* Package = CreatePackage(*(Root + Path.RightChop(FCString::Strlen(TEXT("/Game/")))));
		// There is no file, and nothing to save.
		Package->SetPackageFlags(PKG_InMemoryOnly);
		T* Asset = NewObject<T>(Package, *FPaths::GetCleanFilename(Path), RF_Public | RF_Standalone);
		Asset->AddToRoot();
		Asset->Path = Path;
		Known.Add(Path, Asset);
		return Asset;
	}

	void Announce(UObject* Asset)
	{
		FAssetRegistryModule::AssetCreated(Asset);
		// Unreal would ask to save it otherwise. It stays "newly created": the Content Browser only
		// shows assets without a file if they are that or unsaved.
		Asset->GetOutermost()->SetDirtyFlag(false);
	}

	// Each side shows the mesh as seen along one axis. Opposite sides show the same picture.
	UStaticMesh* MakeBox()
	{
		FMeshDescription Mesh;
		FStaticMeshAttributes Attributes(Mesh);
		Attributes.Register();
		const FPolygonGroupID Group = Mesh.CreatePolygonGroup();
		Attributes.GetPolygonGroupMaterialSlotNames()[Group] = PreviewName;
		const FVector2f Cell(float(SideSize) / MeshWidth, 0.5f);
		const float FirstCell = float(SquareSize) / MeshWidth;
		// A little less than the whole part, or its neighbours show at the edges.
		const float Inset = 0.98f / 100;
		for (int32 Axis = 0; Axis < 3; ++Axis)
		{
			for (int32 Sign = -1; Sign <= 1; Sign += 2)
			{
				TArray<FVertexInstanceID> Corners;
				const int32 A = (Axis + 1) % 3, B = (Axis + 2) % 3;
				const float Order[4][2] = { { -50, -50 }, { 50, -50 }, { 50, 50 }, { -50, 50 } };
				for (int32 Index = 0; Index < 4; ++Index)
				{
					const float* Corner = Order[Sign > 0 ? 3 - Index : Index];
					FVector3f Place, Normal(0);
					Place[Axis] = 50 * Sign;
					Place[A] = Corner[0];
					Place[B] = Corner[1];
					Normal[Axis] = Sign;
					const FVertexID Vertex = Mesh.CreateVertex();
					Attributes.GetVertexPositions()[Vertex] = Place;
					const FVertexInstanceID Instance = Mesh.CreateVertexInstance(Vertex);
					Attributes.GetVertexInstanceNormals()[Instance] = Normal;
					// What is right and up in the picture: Y and Z from the front, -X and Z from the side, Y and X from above.
					const FVector2f Where = Axis == 0 ? FVector2f(Place.Y, Place.Z) : Axis == 1 ? FVector2f(-Place.X, Place.Z) : FVector2f(Place.Y, Place.X);
					Attributes.GetVertexInstanceUVs().Set(Instance, 0, FVector2f(FirstCell + Cell.X * (Axis + 0.5f + Where.X * Inset), Cell.Y * (0.5f - Where.Y * Inset)));
					Corners.Add(Instance);
				}
				Mesh.CreatePolygon(Group, Corners);
			}
		}
		UStaticMesh* Box = NewObject<UStaticMesh>(GetTransientPackage(), TEXT("BDSMPreviewBox"), RF_Transient);
		Box->GetStaticMaterials().Add(FStaticMaterial(nullptr, PreviewName));
		UStaticMesh::FBuildMeshDescriptionsParams Parameters;
		Parameters.bFastBuild = true;
		Parameters.bBuildSimpleCollision = true;
		Parameters.bAllowCpuAccess = true;
		Box->BuildFromMeshDescriptions({ &Mesh }, Parameters);
		return Box;
	}

	UMaterialExpressionCustom* AddCode(UMaterial* Material, const TCHAR* Code, ECustomMaterialOutputType Type, const TCHAR* Input)
	{
		UMaterialExpressionCustom* New = CastChecked<UMaterialExpressionCustom>(
			UMaterialEditingLibrary::CreateMaterialExpression(Material, UMaterialExpressionCustom::StaticClass()));
		New->OutputType = Type;
		New->Code = Code;
		New->Inputs[0].InputName = Input;
		return New;
	}

	// Glass has no shape in the pictures. Whether at least one side shows something.
	bool HasShape(const FImage& Image)
	{
		if (Image.SizeX * SquareSize != Image.SizeY * MeshWidth || Image.Format != ERawImageFormat::BGRA8) return true;
		int32 Solid = 0;
		for (int32 Y = Image.SizeY / 2; Y < Image.SizeY; ++Y)
		{
			const FColor* Row = Image.AsBGRA8().GetData() + int64(Y) * Image.SizeX;
			for (int32 X = Image.SizeY; X < Image.SizeX; ++X) Solid += Row[X].R + Row[X].G + Row[X].B > 25;
		}
		return Solid > FMath::Square(Image.SizeY / 2) / 50;
	}

	UMaterialExpressionTextureSampleParameter2D* AddPicture(UMaterial* Material, const TCHAR* Coordinates)
	{
		UMaterialExpressionTextureSampleParameter2D* Picture = CastChecked<UMaterialExpressionTextureSampleParameter2D>(
			UMaterialEditingLibrary::CreateMaterialExpression(Material, UMaterialExpressionTextureSampleParameter2D::StaticClass()));
		Picture->ParameterName = PreviewName;
		Picture->Texture = LoadObject<UTexture2D>(nullptr, TEXT("/Engine/EngineResources/WhiteSquareTexture.WhiteSquareTexture"));
		UMaterialExpressionCustom* Where = AddCode(Material, Coordinates, CMOT_Float2, TEXT("UV"));
		UMaterialEditingLibrary::ConnectMaterialExpressions(
			UMaterialEditingLibrary::CreateMaterialExpression(Material, UMaterialExpressionTextureCoordinate::StaticClass()), FString(), Where, TEXT("UV"));
		UMaterialEditingLibrary::ConnectMaterialExpressions(Where, FString(), Picture, FString()); // the first input; its name isn't the one in Unreal's code
		return Picture;
	}

	// The plain colours in the pictures are linear, which Unreal doesn't expect of a PNG file.
	UMaterialExpressionCustom* AddColours(UMaterial* Material, const TCHAR* Coordinates)
	{
		UMaterialExpressionCustom* Colours = AddCode(Material, TEXT("return pow(max(Colour, 0), 1 / 2.2);"), CMOT_Float3, TEXT("Colour"));
		UMaterialEditingLibrary::ConnectMaterialExpressions(AddPicture(Material, Coordinates), FString(), Colours, FString());
		return Colours;
	}
}

UStaticMesh* FBDSMGameContent::GetPreviewBox()
{
	if (!PreviewBox) PreviewBox.Reset(MakeBox());
	return PreviewBox.Get();
}

UMaterialInterface* FBDSMGameContent::GetPreviewMaterial()
{
	if (!PreviewMaterial)
	{
		UMaterial* Material = NewObject<UMaterial>(GetTransientPackage(), TEXT("BDSMPreview"), RF_Transient);
		Material->BlendMode = BLEND_Masked;
		Material->bUsedWithInstancedStaticMeshes = true; // those with Repeat
		UMaterialEditingLibrary::ConnectMaterialProperty(AddColours(Material, TEXT("return UV;")), FString(), MP_BaseColor);
		// Any colour means that something is there.
		UMaterialExpressionCustom* Shape = AddCode(Material, TEXT("return dot(Colour, 1) > 0.1;"), CMOT_Float1, TEXT("Colour"));
		UMaterialEditingLibrary::ConnectMaterialExpressions(AddPicture(Material, TEXT("return UV + float2(0, 0.5);")), FString(), Shape, FString());
		UMaterialEditingLibrary::ConnectMaterialProperty(Shape, FString(), MP_OpacityMask);
		Material->PreEditChange(nullptr);
		Material->PostEditChange();
		PreviewMaterial.Reset(Material);
	}
	return PreviewMaterial.Get();
}

static UMaterial* GetSurfaceMaterial()
{
	if (!SurfaceMaterial)
	{
		UMaterial* Material = NewObject<UMaterial>(GetTransientPackage(), TEXT("BDSMSurface"), RF_Transient);
		Material->bUsedWithInstancedStaticMeshes = true;
		Material->bUsedWithSkeletalMesh = true;
		Material->bUsedWithNanite = true;
		// The right half of the picture, again and again.
		UMaterialEditingLibrary::ConnectMaterialProperty(AddColours(Material, TEXT("return float2(0.502 + frac(UV.x) * 0.496, frac(UV.y));")), FString(), MP_BaseColor);
		Material->PreEditChange(nullptr);
		Material->PostEditChange();
		SurfaceMaterial.Reset(Material);
	}
	return SurfaceMaterial.Get();
}

static UMaterial* GetLookMaterial(FBDSMLook::EKind Kind)
{
	TStrongObjectPtr<UMaterial>& Kept = LookMaterials[Kind];
	if (Kept) return Kept.Get();
	UMaterial* Material = NewObject<UMaterial>(GetTransientPackage(), *FString::Printf(TEXT("BDSMLook%d"), int32(Kind)), RF_Transient);
	Material->BlendMode = Kind == FBDSMLook::Glass ? BLEND_Translucent : Kind == FBDSMLook::CutOut ? BLEND_Masked : BLEND_Opaque;
	Material->TwoSided = Kind != FBDSMLook::Solid;
	Material->bUsedWithInstancedStaticMeshes = true;
	Material->bUsedWithSkeletalMesh = true;
	Material->bUsedWithNanite = Kind != FBDSMLook::Glass;
	const auto AddVector = [Material](const TCHAR* Name, const FLinearColor& Value)
	{
		UMaterialExpressionVectorParameter* New = CastChecked<UMaterialExpressionVectorParameter>(UMaterialEditingLibrary::CreateMaterialExpression(Material, UMaterialExpressionVectorParameter::StaticClass()));
		New->ParameterName = Name;
		New->DefaultValue = Value;
		return New;
	};
	const auto Multiply = [Material](UMaterialExpression* A, UMaterialExpression* B, ECustomMaterialOutputType Type, const TCHAR* Code)
	{
		UMaterialExpressionCustom* New = AddCode(Material, Code, Type, TEXT("A"));
		New->Inputs.AddDefaulted();
		New->Inputs[1].InputName = TEXT("B");
		New->Inputs[0].Input.Connect(0, A);
		New->Inputs[1].Input.Connect(0, B);
		return New;
	};
	UMaterialExpression* Where = Multiply(UMaterialEditingLibrary::CreateMaterialExpression(Material, UMaterialExpressionTextureCoordinate::StaticClass()),
		AddVector(TEXT("Tiling"), FLinearColor(1, 1, 0)), CMOT_Float2, TEXT("return A * B.xy;"));
	const auto AddTexture = [Material, Where](const TCHAR* Name, const TCHAR* Default, EMaterialSamplerType Type)
	{
		UMaterialExpressionTextureSampleParameter2D* New = CastChecked<UMaterialExpressionTextureSampleParameter2D>(UMaterialEditingLibrary::CreateMaterialExpression(Material, UMaterialExpressionTextureSampleParameter2D::StaticClass()));
		New->ParameterName = Name;
		New->Texture = LoadObject<UTexture2D>(nullptr, Default);
		New->SamplerType = Type;
		New->Coordinates.Connect(0, Where);
		return New;
	};
	const TCHAR* White = TEXT("/Engine/EngineResources/WhiteSquareTexture.WhiteSquareTexture");
	UMaterialExpressionTextureSampleParameter2D* Colour = AddTexture(TEXT("Colour"), White, SAMPLERTYPE_Color);
	UMaterialEditingLibrary::ConnectMaterialProperty(Multiply(Colour, AddVector(TEXT("Tint"), FLinearColor::White), CMOT_Float3, TEXT("return A.rgb * B.rgb;")), FString(), MP_BaseColor);
	UMaterialEditingLibrary::ConnectMaterialProperty(AddTexture(TEXT("Normal"), TEXT("/Engine/EngineMaterials/DefaultNormal.DefaultNormal"), SAMPLERTYPE_Normal), FString(), MP_Normal);
	const auto AddNumber = [Material](const TCHAR* Name, float Value, EMaterialProperty Property)
	{
		UMaterialExpressionScalarParameter* New = CastChecked<UMaterialExpressionScalarParameter>(UMaterialEditingLibrary::CreateMaterialExpression(Material, UMaterialExpressionScalarParameter::StaticClass()));
		New->ParameterName = Name;
		New->DefaultValue = Value;
		UMaterialEditingLibrary::ConnectMaterialProperty(New, FString(), Property);
	};
	AddNumber(TEXT("Roughness"), Kind == FBDSMLook::Glass ? 0.1f : 0.7f, MP_Roughness);
	if (Kind == FBDSMLook::Glass) AddNumber(TEXT("Opacity"), 0.25f, MP_Opacity);
	if (Kind == FBDSMLook::CutOut)
	{
		// Only one of the two counts; the other is white.
		UMaterialExpressionCustom* Shape = AddCode(Material, TEXT("return A * B.r;"), CMOT_Float1, TEXT("A"));
		Shape->Inputs.AddDefaulted();
		Shape->Inputs[1].InputName = TEXT("B");
		Shape->Inputs[0].Input.Connect(4, Colour); // its alpha
		Shape->Inputs[1].Input.Connect(0, AddTexture(TEXT("Mask"), White, SAMPLERTYPE_Color));
		UMaterialEditingLibrary::ConnectMaterialProperty(Shape, FString(), MP_OpacityMask);
	}
	Material->PreEditChange(nullptr);
	Material->PostEditChange();
	Kept.Reset(Material);
	return Material;
}

static UMaterial* GetPlainMaterial()
{
	if (!PlainMaterial)
	{
		UMaterial* Material = NewObject<UMaterial>(GetTransientPackage(), TEXT("BDSMPlain"), RF_Transient);
		UMaterialExpressionConstant3Vector* Colour = CastChecked<UMaterialExpressionConstant3Vector>(
			UMaterialEditingLibrary::CreateMaterialExpression(Material, UMaterialExpressionConstant3Vector::StaticClass()));
		Colour->Constant = FLinearColor(0.2f, 0.2f, 0.2f);
		UMaterialEditingLibrary::ConnectMaterialProperty(Colour, FString(), MP_BaseColor);
		Material->PreEditChange(nullptr);
		Material->PostEditChange();
		PlainMaterial.Reset(Material);
	}
	return PlainMaterial.Get();
}

const UBDSMGameMaterial* FBDSMGameContent::FindGameMaterial(const UMaterialInterface* Material)
{
	for (; Material; Material = Cast<UMaterialInstance>(Material) ? CastChecked<UMaterialInstance>(Material)->Parent : nullptr)
		if (const UBDSMGameMaterial* Own = Cast<UBDSMGameMaterial>(Material)) return Own;
	return nullptr;
}

// Unreal has prepared how to draw what uses a material. With another parent, that must be made again, or Unreal
// crashes; the context does it when it ends.
static void SetParent(UBDSMGameMaterial* Material, UMaterialInterface* Parent, FMaterialUpdateContext& Context)
{
	Context.AddMaterialInstance(Material);
	Material->SetParentEditorOnly(Parent);
	Material->PostEditChange();
	Material->GetOutermost()->SetDirtyFlag(false);
}

FBDSMGameContent::FPlain::FPlain(const TArray<UBDSMGameMaterial*>& Materials) : Changed(Materials)
{
	FMaterialUpdateContext Context;
	for (UBDSMGameMaterial* One : Changed)
	{
		Before.Add(One->Parent);
		SetParent(One, GetPlainMaterial(), Context);
	}
}

FBDSMGameContent::FPlain::~FPlain()
{
	FMaterialUpdateContext Context;
	for (int32 Index = 0; Index < Changed.Num(); ++Index) SetParent(Changed[Index], Before[Index], Context);
}

static void Show(const FLook& One, FMaterialUpdateContext& Context)
{
	UBDSMGameMaterial* Material = One.Material;
	Material->ClearParameterValuesEditorOnly();
	if (One.bFound)
	{
		if (One.Look.Colour) Material->SetTextureParameterValueEditorOnly(FName("Colour"), One.Look.Colour);
		if (One.Look.Normal) Material->SetTextureParameterValueEditorOnly(FName("Normal"), One.Look.Normal);
		if (One.Look.Mask) Material->SetTextureParameterValueEditorOnly(FName("Mask"), One.Look.Mask);
		Material->SetVectorParameterValueEditorOnly(FName("Tint"), One.Look.Tint);
		Material->SetVectorParameterValueEditorOnly(FName("Tiling"), FLinearColor(One.Look.Tiling.X, One.Look.Tiling.Y, 0));
	}
	else Material->SetTextureParameterValueEditorOnly(PreviewName, FBDSMGameContent::GetPreview(Material->Path));
	SetParent(Material, One.bFound ? GetLookMaterial(One.Look.Kind) : GetSurfaceMaterial(), Context);
}

// Gives the materials of the open level their pictures. Nothing tells when a level starts to use one.
static void FindMaterialsInUse()
{
	UWorld* World = GEditor ? GEditor->GetEditorWorldContext().World() : nullptr;
	TSet<UBDSMGameMaterial*> Now;
	if (World)
	{
		for (TActorIterator<AActor> It(World); It; ++It)
		{
			It->ForEachComponent<UMeshComponent>(false, [&Now](const UMeshComponent* Component)
			{
				for (int32 Index = 0; Index < Component->GetNumMaterials(); ++Index)
					if (const UBDSMGameMaterial* Own = FBDSMGameContent::FindGameMaterial(Component->GetMaterial(Index))) Now.Add(const_cast<UBDSMGameMaterial*>(Own));
			});
		}
	}
	for (UBDSMGameMaterial* One : Now) if (!InUse.Contains(One)) ToShow.AddUnique(One);
	TUniquePtr<FMaterialUpdateContext> Context;
	for (UBDSMGameMaterial* One : InUse)
	{
		if (Now.Contains(One)) continue;
		if (!Context) Context = MakeUnique<FMaterialUpdateContext>();
		// Lets go of its textures.
		ToShow.Remove(One);
		Looks.RemoveAll([One](const FLook& Ready) { return Ready.Material == One; });
		One->ClearParameterValuesEditorOnly();
		SetParent(One, GetSurfaceMaterial(), *Context);
	}
	InUse = MoveTemp(Now);
}

// The game adds a line to this file for each picture it has made.
static void ReadNewPictures()
{
	const FString Folder = FBDSMAssetList::GetFolder();
	const FString File = Folder / TEXT("previews.txt");
	const int64 Size = Folder.IsEmpty() ? 0 : FMath::Max<int64>(IFileManager::Get().FileSize(*File), 0);
	if (File != LogOf || LogRead < 0 || Size < LogRead)
	{
		LogOf = File;
		LogRead = Size;
		return;
	}
	if (Size == LogRead) return;
	TArray<uint8> Bytes;
	const TUniquePtr<FArchive> Reader(IFileManager::Get().CreateFileReader(*File, FILEREAD_AllowWrite | FILEREAD_Silent));
	if (!Reader) return;
	Bytes.SetNumUninitialized(FMath::Min<int64>(Size - LogRead, 1 << 20));
	Reader->Seek(LogRead);
	Reader->Serialize(Bytes.GetData(), Bytes.Num());
	int32 End = Bytes.FindLast('\n');
	if (End == INDEX_NONE) return;
	LogRead += End + 1;
	TArray<FString> Lines;
	FString(End, reinterpret_cast<const ANSICHAR*>(Bytes.GetData())).ParseIntoArrayLines(Lines);
	const TSet<FString> Paths(Lines);
	for (const FString& Path : Paths)
	{
		UObject** Found = Known.Find(Path);
		if (!Found) continue;
		UThumbnailManager::Get().GetOnThumbnailDirtied().Broadcast(FSoftObjectPath(*Found));
		UBDSMGameMaterial* Material = Cast<UBDSMGameMaterial>(*Found);
		if (Material && InUse.Contains(Material)) ToShow.AddUnique(Material);
	}
	if (UWorld* World = GEditor ? GEditor->GetEditorWorldContext().World() : nullptr)
		for (TActorIterator<ABDSMGameAsset> It(World); It; ++It) if (Paths.Contains(It->Asset)) It->UpdatePreview();
}

// Reads what the open level needs, a little in each frame, so that Unreal stays usable.
static void ShowNext()
{
	constexpr double Most = 0.02;
	const double Started = FPlatformTime::Seconds();
	static int32 Models = 0, Materials = 0;
	static double Needed = 0;
	const TSet<FString> New(BDSMGameModels::ReadNext(Most));
	Models += New.Num();
	UWorld* World = GEditor && !New.IsEmpty() ? GEditor->GetEditorWorldContext().World() : nullptr;
	if (World) for (TActorIterator<ABDSMGameAsset> It(World); It; ++It) if (New.Contains(It->Asset)) It->UpdatePreview();
	if (World) for (TActorIterator<ABDSMCharacter> It(World); It; ++It) if (New.Contains(It->Mesh) || New.Contains(It->Animation)) It->UpdatePreview();
	while (!ToShow.IsEmpty() && FPlatformTime::Seconds() - Started < Most)
	{
		FLook& Next = Looks.AddDefaulted_GetRef();
		Next.Material = ToShow.Pop(EAllowShrinking::No);
		Next.bFound = BDSMGameModels::GetLook(Next.Material->Path, Next.Look);
		for (UTexture2D* One : { Next.Look.Colour, Next.Look.Normal, Next.Look.Mask }) Next.Textures.Emplace(One);
	}
	// The change itself makes Unreal wait for the graphics card, however many materials there are.
	static double Changed = 0;
	if (!Looks.IsEmpty() && (ToShow.IsEmpty() || Started - Changed > 1))
	{
		FMaterialUpdateContext Context;
		for (const FLook& One : Looks) Show(One, Context);
		Materials += Looks.Num();
		Looks.Reset();
		Changed = Started;
	}
	if (Models + Materials == 0) return;
	const double Spent = FPlatformTime::Seconds() - Started;
	Needed += Spent;
	if (!New.IsEmpty() || !ToShow.IsEmpty() || !Looks.IsEmpty() || Spent > 0.001) return;
	UE_LOG(LogTemp, Display, TEXT("BDSM: %d models and %d materials of the game shown, %.1f s of work"), Models, Materials, Needed);
	Models = Materials = 0;
	Needed = 0;
}

static bool Tick(float)
{
	static double Last = 0;
	ShowNext();
	if (FPlatformTime::Seconds() - Last < 1) return true;
	Last = FPlatformTime::Seconds();
	FBDSMGameContent::Refresh();
	ReadNewPictures();
	FindMaterialsInUse();
	return true;
}

UTexture2D* FBDSMGameContent::GetPreview(const FString& Path)
{
	const FString Folder = FBDSMAssetList::GetFolder();
	if (Folder.IsEmpty()) return nullptr;
	const FString File = Folder / TEXT("previews") + Path + TEXT(".png");
	const FDateTime Time = IFileManager::Get().GetTimeStamp(*File);
	FPicture* Found = Pictures.Find(Path);
	if (!Found || Found->Time != Time)
	{
		FImage Image;
		const bool bRead = Time != FDateTime::MinValue() && FImageUtils::LoadImage(*File, Image);
		UTexture2D* Texture = bRead ? FImageUtils::CreateTexture2DFromImage(Image) : nullptr;
		if (Pictures.Num() >= MostPictures)
		{
			Pictures.ValueSort([](const FPicture& A, const FPicture& B) { return A.Used > B.Used; });
			TArray<FString> Paths;
			Pictures.GetKeys(Paths);
			for (int32 Index = MostPictures / 2; Index < Paths.Num(); ++Index) Pictures.Remove(Paths[Index]);
		}
		Found = &Pictures.Add(Path);
		Found->Texture.Reset(Texture);
		Found->Time = Time;
		Found->bShape = bRead && HasShape(Image);
	}
	Found->Used = FPlatformTime::Seconds();
	return Found->Texture.Get();
}

bool FBDSMGameContent::HasPreviewBox(const FString& Path)
{
	return GetPreview(Path) && Pictures[Path].bShape;
}

UBDSMGameMesh* FBDSMGameContent::FindMesh(const FString& Path)
{
	UObject** Found = Known.Find(Path);
	return Found ? Cast<UBDSMGameMesh>(*Found) : nullptr;
}

UBDSMGameMaterial* FBDSMGameContent::FindMaterial(const FString& Path)
{
	UObject** Found = Known.Find(Path);
	return Found ? Cast<UBDSMGameMaterial>(*Found) : nullptr;
}

UBDSMGameMaterial* FBDSMGameContent::AddMaterial(const FString& Path)
{
	UBDSMGameMaterial* Material = AddAsset<UBDSMGameMaterial>(Path);
	Material->SetParentEditorOnly(GetSurfaceMaterial(), false);
	return Material;
}

void FBDSMGameContent::Refresh()
{
	static FDateTime ReadAt;
	const FBDSMAssetList& List = FBDSMAssetList::Get();
	if (List.GetTime() == ReadAt) return;
	ReadAt = List.GetTime();
	const double Started = FPlatformTime::Seconds();
	TArray<UObject*> Added;
	for (const TSharedPtr<FBDSMMeshInfo>& One : List.Meshes)
	{
		UObject** Old = Known.Find(One->Path);
		UBDSMGameMesh* Mesh = Old ? Cast<UBDSMGameMesh>(*Old) : AddAsset<UBDSMGameMesh>(One->Path);
		if (!Mesh) continue;
		Mesh->Size = One->Size;
		Mesh->Triangles = One->Triangles;
		Mesh->bSolid = One->bSolid;
		if (!Old) Added.Add(Mesh);
	}
	for (const FString& Path : List.Materials)
	{
		if (Known.Contains(Path)) continue;
		UBDSMGameMaterial* Material = AddAsset<UBDSMGameMaterial>(Path);
		Material->SetParentEditorOnly(GetSurfaceMaterial(), false);
		Added.Add(Material);
	}
	for (const FBDSMSoundInfo& One : List.Sounds)
	{
		UObject** Old = Known.Find(One.Path);
		UBDSMGameSound* Sound = Old ? Cast<UBDSMGameSound>(*Old) : AddAsset<UBDSMGameSound>(One.Path);
		if (!Sound) continue;
		Sound->Seconds = One.Seconds;
		Sound->bLoops = One.bLoops;
		if (!Old) Added.Add(Sound);
	}
	for (UObject* One : Added) Announce(One);
	if (!Added.IsEmpty()) UE_LOG(LogTemp, Display, TEXT("BDSM: %d assets of the game added in %.1f s"), Added.Num(), FPlatformTime::Seconds() - Started);
}

void FBDSMGameContent::Start()
{
	// A folder that stays empty.
	FPackageName::RegisterMountPoint(Root, FPaths::ProjectSavedDir() / TEXT("Bodycam/"));
	if (!IsRunningCommandlet())
	{
		UThumbnailManager::Get().RegisterCustomRenderer(UBDSMGameMesh::StaticClass(), UBDSMThumbnailRenderer::StaticClass());
		UThumbnailManager::Get().RegisterCustomRenderer(UBDSMGameMaterial::StaticClass(), UBDSMThumbnailRenderer::StaticClass());
		Ticker = FTSTicker::GetCoreTicker().AddTicker(FTickerDelegate::CreateStatic(&Tick));
	}
	Refresh();
}

void FBDSMGameContent::Stop()
{
	Pictures.Reset();
	PreviewBox.Reset();
	PreviewMaterial.Reset();
	SurfaceMaterial.Reset();
	PlainMaterial.Reset();
	for (TStrongObjectPtr<UMaterial>& One : LookMaterials) One.Reset();
	InUse.Reset();
	ToShow.Reset();
	Looks.Reset();
	BDSMGameSounds::Stop();
	BDSMGameModels::Close();
	FTSTicker::RemoveTicker(Ticker);
}

static FString PathOf(const UObject* Object)
{
	if (const UBDSMGameMesh* Mesh = Cast<UBDSMGameMesh>(Object)) return Mesh->Path;
	const UBDSMGameMaterial* Material = Cast<UBDSMGameMaterial>(Object);
	return Material ? Material->Path : FString();
}

TConstArrayView<FAssetCategoryPath> UBDSMGameAssetDefinition::GetAssetCategories() const
{
	static const TArray<FAssetCategoryPath> Categories = { FAssetCategoryPath(NSLOCTEXT("BDSMDevKit", "Category", "Bodycam")) };
	return Categories;
}

static void PlayOrStop(const FAssetData& Asset)
{
	const UBDSMGameSound* Sound = Cast<UBDSMGameSound>(Asset.GetAsset());
	if (!Sound) return;
	if (BDSMGameSounds::IsPlaying(Sound->Path)) return BDSMGameSounds::Stop();
	if (BDSMGameSounds::Play(Sound->Path)) return;
	FNotificationInfo Message(NSLOCTEXT("BDSMDevKit", "NoSound", "This sound can't be played in Unreal. Maps can still use it."));
	Message.ExpireDuration = 5;
	FSlateNotificationManager::Get().AddNotification(Message);
}

EAssetCommandResult UBDSMGameSoundDefinition::OpenAssets(const FAssetOpenArgs& Arguments) const
{
	if (!Arguments.Assets.IsEmpty()) PlayOrStop(Arguments.Assets[0]);
	return EAssetCommandResult::Handled;
}

// The button on its picture.
bool UBDSMGameSoundDefinition::GetThumbnailActionOverlay(const FAssetData& Asset, FAssetActionThumbnailOverlayInfo& Overlay) const
{
	const auto IsPlaying = [Asset]
	{
		const UBDSMGameSound* Sound = Cast<UBDSMGameSound>(Asset.FastGetAsset());
		return Sound && BDSMGameSounds::IsPlaying(Sound->Path);
	};
	Overlay.ActionImageWidget = SNew(SImage).Image_Lambda([IsPlaying] { return FAppStyle::GetBrush(IsPlaying() ? "ContentBrowser.AssetAction.StopIcon" : "ContentBrowser.AssetAction.PlayIcon"); });
	Overlay.ActionButtonArgs = SButton::FArguments()
		.ToolTipText_Lambda([IsPlaying] { return IsPlaying() ? NSLOCTEXT("BDSMDevKit", "StopSound", "Stop this sound") : NSLOCTEXT("BDSMDevKit", "PlaySound", "Play this sound"); })
		.OnClicked_Lambda([Asset] { PlayOrStop(Asset); return FReply::Handled(); });
	return true;
}

bool UBDSMThumbnailRenderer::CanVisualizeAsset(UObject*) { return true; }

void UBDSMThumbnailRenderer::GetThumbnailSize(UObject* Object, float Zoom, uint32& OutWidth, uint32& OutHeight) const
{
	OutWidth = OutHeight = FMath::TruncToInt(Zoom * 256);
}

void UBDSMThumbnailRenderer::Draw(UObject* Object, int32 X, int32 Y, uint32 Width, uint32 Height, FRenderTarget*, FCanvas* Canvas, bool)
{
	const UTexture2D* Picture = FBDSMGameContent::GetPreview(PathOf(Object));
	if (!Picture || !Picture->GetResource())
	{
		// Not made yet.
		Canvas->DrawTile(X, Y, Width, Height, 0, 0, 1, 1, FLinearColor(0.02f, 0.02f, 0.02f));
		return;
	}
	FCanvasTileItem Tile(FVector2D(X, Y), Picture->GetResource(), FVector2D(Width, Height), FVector2D(0, 0),
		FVector2D(double(Picture->GetSizeY()) / Picture->GetSizeX(), 1), FLinearColor::White);
	Tile.BlendMode = SE_BLEND_Opaque;
	Canvas->DrawItem(Tile);
}

UBDSMGameMeshFactory::UBDSMGameMeshFactory()
{
	DisplayName = NSLOCTEXT("BDSMDevKit", "GameMesh", "BDSM Game Asset");
	NewActorClass = ABDSMGameAsset::StaticClass();
	bShowInEditorQuickMenu = false;
}

bool UBDSMGameMeshFactory::CanCreateActorFrom(const FAssetData& Asset, FText& Problem)
{
	return Asset.IsValid() && Asset.IsInstanceOf(UBDSMGameMesh::StaticClass());
}

void UBDSMGameMeshFactory::PostSpawnActor(UObject* Asset, AActor* Actor)
{
	Super::PostSpawnActor(Asset, Actor);
	const UBDSMGameMesh* Mesh = Cast<UBDSMGameMesh>(Asset);
	ABDSMGameAsset* Own = Cast<ABDSMGameAsset>(Actor);
	if (!Mesh || !Own) return;
	Own->bSolid = Mesh->bSolid;
	Own->SetAsset(Mesh->Path);
}

UObject* UBDSMGameMeshFactory::GetAssetFromActorInstance(AActor* Actor)
{
	const ABDSMGameAsset* Own = Cast<ABDSMGameAsset>(Actor);
	return Own ? FBDSMGameContent::FindMesh(Own->Asset) : nullptr;
}

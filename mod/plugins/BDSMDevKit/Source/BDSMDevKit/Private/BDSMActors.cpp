#include "BDSMActors.h"

#include "BDSMProject.h"
#include "BDSMAssetList.h"
#include "BDSMGameContent.h"
#include "BDSMGameModels.h"
#include "Animation/AnimSequence.h"
#include "Components/ArrowComponent.h"
#include "Components/BillboardComponent.h"
#include "Components/BoxComponent.h"
#include "Components/CapsuleComponent.h"
#include "Components/InstancedStaticMeshComponent.h"
#include "Components/SkeletalMeshComponent.h"
#include "Components/StaticMeshComponent.h"
#include "Components/TextRenderComponent.h"
#include "Engine/CollisionProfile.h"
#include "Engine/SkeletalMesh.h"
#include "Engine/StaticMesh.h"
#include "Engine/Texture2D.h"
#include "Materials/MaterialInstanceDynamic.h"
#include "UObject/ConstructorHelpers.h"

namespace
{
	const FVector PlayerHalf(35, 35, 90);

	void AddBody(AActor& Actor, FColor Colour)
	{
		UCapsuleComponent* Body = Actor.CreateDefaultSubobject<UCapsuleComponent>(TEXT("Body"));
		Body->SetupAttachment(Actor.GetRootComponent());
		Body->InitCapsuleSize(PlayerHalf.X, PlayerHalf.Z);
		Body->SetRelativeLocation(FVector(0, 0, PlayerHalf.Z));
		Body->SetCollisionProfileName(UCollisionProfile::NoCollision_ProfileName);
		Body->ShapeColor = Colour;
	}

	void AddArrow(AActor& Actor, FColor Colour, float Height)
	{
		UArrowComponent* Arrow = Actor.CreateDefaultSubobject<UArrowComponent>(TEXT("Arrow"));
		Arrow->SetupAttachment(Actor.GetRootComponent());
		Arrow->SetRelativeLocation(FVector(0, 0, Height));
		Arrow->ArrowColor = Colour;
	}
}

ABDSMActor::ABDSMActor()
{
	bIsEditorOnlyActor = true;
	PrimaryActorTick.bCanEverTick = false;
	RootComponent = CreateDefaultSubobject<USceneComponent>(TEXT("Root"));
	Caption = CreateDefaultSubobject<UTextRenderComponent>(TEXT("Caption"));
	Caption->SetupAttachment(RootComponent);
	Caption->SetHorizontalAlignment(EHTA_Center);
	Caption->SetWorldSize(24);
	Caption->SetRelativeLocation(FVector(0, 0, 200));
	Caption->SetUsingAbsoluteScale(true);
	Caption->SetCollisionProfileName(UCollisionProfile::NoCollision_ProfileName);
}

FString ABDSMActor::GetCaption() const { return GetActorLabel(); }

void ABDSMActor::OnConstruction(const FTransform& Transform)
{
	Super::OnConstruction(Transform);
	Caption->SetText(FText::FromString(GetCaption()));
}

ABDSMPlayerStart::ABDSMPlayerStart()
{
	AddBody(*this, FColor(60, 160, 255));
	AddArrow(*this, FColor(60, 160, 255), 160);
}

ABDSMZombieSpawn::ABDSMZombieSpawn() { AddBody(*this, FColor(230, 60, 40)); }

ABDSMMarker::ABDSMMarker()
{
	AddArrow(*this, FColor(250, 210, 40), 20);
	Caption->SetRelativeLocation(FVector(0, 0, 60));
}

ABDSMBox::ABDSMBox()
{
	Box = CreateDefaultSubobject<UBoxComponent>(TEXT("Box"));
	Box->SetupAttachment(RootComponent);
	Box->SetCollisionProfileName(UCollisionProfile::NoCollision_ProfileName);
	Box->SetLineThickness(4);
}

void ABDSMBox::OnConstruction(const FTransform& Transform)
{
	Super::OnConstruction(Transform);
	Box->SetBoxExtent(Extent, false);
}

FVector ABDSMBox::GetSize() const { return Extent * GetActorScale3D().GetAbs() * 2; }

ABDSMZombieZone::ABDSMZombieZone() { Box->ShapeColor = FColor(230, 60, 40); }
ABDSMWalkable::ABDSMWalkable() { Box->ShapeColor = FColor(60, 200, 90); }

ABDSMTrigger::ABDSMTrigger()
{
	Extent = FVector(200, 200, 150);
	Box->ShapeColor = FColor(250, 210, 40);
}

ABDSMButton::ABDSMButton()
{
	UBoxComponent* Box = CreateDefaultSubobject<UBoxComponent>(TEXT("Box"));
	Box->SetupAttachment(RootComponent);
	Box->SetCollisionProfileName(UCollisionProfile::NoCollision_ProfileName);
	Box->InitBoxExtent(FVector(10));
	Box->ShapeColor = FColor(250, 210, 40);
	Caption->SetRelativeLocation(FVector(0, 0, 25));
}

ABDSMText::ABDSMText()
{
	Words = CreateDefaultSubobject<UTextRenderComponent>(TEXT("Words"));
	Words->SetupAttachment(RootComponent);
	Words->SetHorizontalAlignment(EHTA_Center);
	Words->SetVerticalAlignment(EVRTA_TextCenter);
	Words->SetUsingAbsoluteScale(true); // the game only knows Size
	Words->SetCollisionProfileName(UCollisionProfile::NoCollision_ProfileName);
}

void ABDSMText::OnConstruction(const FTransform& Transform)
{
	Super::OnConstruction(Transform);
	Words->SetText(FText::AsCultureInvariant(Text));
	Words->SetWorldSize(Size);
	Words->SetTextRenderColor(Colour);
	Caption->SetRelativeLocation(FVector(0, 0, Size + 10));
}

ABDSMGameThing::ABDSMGameThing()
{
	static ConstructorHelpers::FObjectFinder<UStaticMesh> Cube(TEXT("/Engine/BasicShapes/Cube.Cube"));
	Shape = CreateDefaultSubobject<UStaticMeshComponent>(TEXT("Shape"));
	Shape->SetupAttachment(RootComponent);
	Shape->SetStaticMesh(Cube.Object);
}

void ABDSMGameThing::SetShape(const FVector& Middle, const FVector& Size)
{
	Shape->SetRelativeLocation(Middle);
	Shape->SetRelativeScale3D(Size / 100);
	Caption->SetRelativeLocation(Middle + FVector(0, 0, Size.Z / 2 + 10));
}

// Both as measured in the game.
ABDSMDoor::ABDSMDoor() { SetShape(FVector(0, 0, 164), FVector(54, 218, 331)); }
ABDSMWeaponBox::ABDSMWeaponBox() { SetShape(FVector(0, 0, 36), FVector(209, 64, 75)); }

ABDSMGameAsset::ABDSMGameAsset()
{
	static ConstructorHelpers::FObjectFinder<UStaticMesh> Cube(TEXT("/Engine/BasicShapes/Cube.Cube"));
	Outline = CreateDefaultSubobject<UBoxComponent>(TEXT("Outline"));
	Outline->SetupAttachment(RootComponent);
	Outline->SetCollisionProfileName(UCollisionProfile::NoCollision_ProfileName);
	Outline->ShapeColor = FColor(180, 120, 255);
	Shape = CreateDefaultSubobject<UStaticMeshComponent>(TEXT("Shape"));
	Shape->SetupAttachment(RootComponent);
	Shape->SetStaticMesh(Cube.Object);
}

FString ABDSMGameAsset::GetCaption() const
{
	if (Asset.IsEmpty()) return TEXT("no asset");
	return FPaths::GetCleanFilename(Asset) + (GetCount() > 1 ? FString::Printf(TEXT("\n%d x %d x %d"), Repeat.X, Repeat.Y, Repeat.Z) : FString());
}

int64 ABDSMGameAsset::GetCount() const { return int64(FMath::Max(1, Repeat.X)) * FMath::Max(1, Repeat.Y) * FMath::Max(1, Repeat.Z); }

FVector ABDSMGameAsset::GetStep() const
{
	// Many meshes are some millimetres larger than what they are made for.
	const auto Side = [](double Own, double Full) { return Own != 0 ? Own : FMath::RoundToDouble(Full); };
	return FVector(Side(Step.X, Size.X), Side(Step.Y, Size.Y), Side(Step.Z, Size.Z));
}

TArray<FVector> ABDSMGameAsset::GetPlaces() const
{
	// More than the game takes are not needed; the check reports them.
	constexpr int32 Most = 5001;
	const FVector Way = GetStep();
	TArray<FVector> Places;
	Places.Reserve(FMath::Min<int64>(GetCount(), Most));
	for (int32 Z = 0; Z < FMath::Max(1, Repeat.Z); ++Z)
		for (int32 Y = 0; Y < FMath::Max(1, Repeat.Y); ++Y)
			for (int32 X = 0; X < FMath::Max(1, Repeat.X); ++X)
			{
				if (Places.Num() == Most) return Places;
				Places.Add(Way * FVector(X, Y, Z));
			}
	return Places;
}

void ABDSMGameAsset::OnConstruction(const FTransform& Transform)
{
	Super::OnConstruction(Transform);
	const FVector Shown = Size.ComponentMax(FVector(1));
	const FVector Last = GetStep() * FVector(FMath::Max(1, Repeat.X) - 1, FMath::Max(1, Repeat.Y) - 1, FMath::Max(1, Repeat.Z) - 1);
	Outline->SetRelativeLocation(Middle + Last / 2);
	Outline->SetBoxExtent((Shown + Last.GetAbs()) / 2, false);
	Shape->SetRelativeLocation(Middle);
	Shape->SetRelativeScale3D(Shown / 100);
	Caption->SetRelativeLocation(Middle + FVector(0, 0, Shown.Z / 2 + 10));
	UpdatePreview();
}

void ABDSMGameAsset::PostRegisterAllComponents()
{
	Super::PostRegisterAllComponents();
	UpdatePreview();
}

void ABDSMGameAsset::UpdatePreview()
{
	const bool bPlain = IsTemplate() || IsRunningCommandlet();
	UStaticMesh* Model = bPlain ? nullptr : BDSMGameModels::Get(Asset);
	UTexture2D* Picture = bPlain || Model || !FBDSMGameContent::HasPreviewBox(Asset) ? nullptr : FBDSMGameContent::GetPreview(Asset);
	const bool bShown = Model || Picture;
	if (bShown && !Preview)
	{
		Preview = NewObject<UStaticMeshComponent>(this, NAME_None, RF_Transient);
		Preview->SetupAttachment(RootComponent);
		Preview->RegisterComponent();
	}
	const FTransform Box(FQuat::Identity, Middle, Size.ComponentMax(FVector(1)) / 100);
	// The real mesh has the same shapes for collisions as in the game.
	const auto GetProfile = [](bool bBlocks) { return bBlocks ? UCollisionProfile::BlockAll_ProfileName : UCollisionProfile::NoCollision_ProfileName; };
	Shape->SetCollisionProfileName(GetProfile(bSolid && !Model));
	if (Preview)
	{
		Preview->SetCollisionProfileName(GetProfile(bSolid && Model));
		// Show Collision draws the shapes in this colour: the same asset, the same colour.
		Preview->bOverrideWireframeColor = true;
		Preview->WireframeColorOverride = FLinearColor::MakeFromHSV8(uint8(GetTypeHash(Asset) % 256), 130, 255).ToFColor(true);
		Preview->SetRelativeTransform(Model ? FTransform::Identity : Box);
		Preview->SetVisibility(bShowBox && bShown);
		Preview->EmptyOverrideMaterials();
		if (bShown) Preview->SetStaticMesh(Model ? Model : FBDSMGameContent::GetPreviewBox());
		if (Picture)
		{
			UMaterialInstanceDynamic* Material = UMaterialInstanceDynamic::Create(FBDSMGameContent::GetPreviewMaterial(), Preview);
			Material->SetTextureParameterValue(TEXT("Preview"), Picture);
			Preview->SetMaterial(0, Material);
		}
	}
	Shape->SetVisibility(bShowBox && !bShown);
	Caption->SetVisibility(!bShown);
	UpdateCopies(bShown ? Preview->GetStaticMesh().Get() : Shape->GetStaticMesh().Get(), Picture ? Preview->GetMaterial(0) : nullptr, Model ? FTransform::Identity : Box);
}

void ABDSMGameAsset::UpdateCopies(UStaticMesh* Mesh, UMaterialInterface* Material, const FTransform& First)
{
	if (GetCount() == 1 && !Copies) return;
	if (!Copies)
	{
		Copies = NewObject<UInstancedStaticMeshComponent>(this, NAME_None, RF_Transient);
		Copies->SetupAttachment(RootComponent);
		Copies->RegisterComponent();
	}
	Copies->ClearInstances();
	Copies->SetStaticMesh(Mesh);
	Copies->EmptyOverrideMaterials();
	if (Material) Copies->SetMaterial(0, Material);
	Copies->SetCollisionProfileName(bSolid ? UCollisionProfile::BlockAll_ProfileName : UCollisionProfile::NoCollision_ProfileName);
	Copies->SetVisibility(bShowBox);
	TArray<FTransform> All;
	for (const FVector& Place : GetPlaces()) All.Emplace(First.GetRotation(), First.GetTranslation() + Place, First.GetScale3D());
	All.RemoveAt(0);
	Copies->AddInstances(All, false);
}

void ABDSMGameAsset::PostEditChangeProperty(FPropertyChangedEvent& Event)
{
	if (Event.GetPropertyName() == GET_MEMBER_NAME_CHECKED(ABDSMGameAsset, Asset)) SetAsset(Asset);
	Super::PostEditChangeProperty(Event);
}

bool ABDSMGameAsset::SetAsset(const FString& Path)
{
	Modify();
	Asset = Path.TrimStartAndEnd();
	const FBDSMMeshInfo* Found = FBDSMAssetList::Get().FindMesh(Asset);
	if (Found)
	{
		Asset = Found->Path;
		Middle = Found->Middle;
		Size = Found->Size;
	}
	RerunConstructionScripts();
	return Found != nullptr;
}

ABDSMCharacter::ABDSMCharacter()
{
	AddBody(*this, FColor(180, 120, 255));
	// Unreal's characters look along Y.
	AddArrow(*this, FColor(180, 120, 255), 160);
	FindComponentByClass<UArrowComponent>()->SetRelativeRotation(FRotator(0, 90, 0));
}

void ABDSMCharacter::OnConstruction(const FTransform& Transform)
{
	Super::OnConstruction(Transform);
	UpdatePreview();
}

void ABDSMCharacter::PostRegisterAllComponents()
{
	Super::PostRegisterAllComponents();
	UpdatePreview();
}

void ABDSMCharacter::UpdatePreview()
{
	const bool bPlain = IsTemplate() || IsRunningCommandlet();
	USkeletalMesh* Model = bPlain ? nullptr : BDSMGameModels::GetCharacter(Mesh);
	UAnimSequence* Moves = bPlain || Animation.IsEmpty() ? nullptr : BDSMGameModels::GetAnimation(Animation);
	// As in the game: with another skeleton it doesn't move.
	if (Moves && Model && Moves->GetSkeleton() != Model->GetSkeleton()) Moves = nullptr;
	if (Model && !Preview)
	{
		Preview = NewObject<USkeletalMeshComponent>(this, NAME_None, RF_Transient);
		Preview->SetupAttachment(RootComponent);
		Preview->SetCollisionProfileName(UCollisionProfile::NoCollision_ProfileName);
		Preview->RegisterComponent();
		Preview->SetUpdateAnimationInEditor(true); // only counts once it is registered
	}
	if (Preview)
	{
		const bool bNew = Preview->GetSkeletalMeshAsset() != Model;
		if (bNew) Preview->SetSkeletalMeshAsset(Model);
		Preview->SetVisibility(Model != nullptr);
		// It goes on while the character is moved to another place.
		if (Model && (bNew || Shown != Moves || bShownLoop != bLoop))
		{
			if (Moves) Preview->PlayAnimation(Moves, bLoop);
			else Preview->SetAnimation(nullptr);
			Shown = Moves;
			bShownLoop = bLoop;
		}
	}
	FindComponentByClass<UCapsuleComponent>()->SetVisibility(!Model);
	Caption->SetVisibility(!Model);
}

FString ABDSMCharacter::GetCaption() const
{
	return Mesh.IsEmpty() ? TEXT("no mesh") : FPaths::GetCleanFilename(Mesh) + (Animation.IsEmpty() ? FString() : TEXT("\n") + FPaths::GetCleanFilename(Animation));
}

TArray<FString> ABDSMCharacter::GetMeshes() const { return FBDSMAssetList::Get().Characters; }

TArray<FString> ABDSMCharacter::GetAnimations() const
{
	const FBDSMAssetList& List = FBDSMAssetList::Get();
	const FString Own = List.GetSkeleton(Mesh);
	TArray<FString> Found = List.Animations.FilterByPredicate([&](const FString& One) { return List.GetSkeleton(One) == Own; });
	Found.Insert(FString(), 0);
	return Found;
}

ABDSMMapSettings::ABDSMMapSettings() {}

void ABDSMMapSettings::PostRegisterAllComponents()
{
	Super::PostRegisterAllComponents();
	const FString File = BDSMProject::GetFolder() / TEXT("mod.toml");
	if (BDSMProject::GetFolder().IsEmpty() || IsTemplate()) return;
	Id = BDSMProject::ReadValue(File, TEXT("id"));
	Title = BDSMProject::ReadValue(File, TEXT("name"));
}

bool ABDSMMapSettings::CanEditChange(const FProperty* Property) const
{
	const FName Name = Property ? Property->GetFName() : NAME_None;
	const bool bGiven = Name == GET_MEMBER_NAME_CHECKED(ABDSMMapSettings, Id) || Name == GET_MEMBER_NAME_CHECKED(ABDSMMapSettings, Title);
	return Super::CanEditChange(Property) && !(bGiven && !BDSMProject::GetFolder().IsEmpty());
}

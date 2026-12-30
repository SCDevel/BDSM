#include "BDSMActors.h"

#include "BDSMProject.h"
#include "BDSMAssetList.h"
#include "BDSMGameContent.h"
#include "Components/ArrowComponent.h"
#include "Components/BillboardComponent.h"
#include "Components/BoxComponent.h"
#include "Components/CapsuleComponent.h"
#include "Components/StaticMeshComponent.h"
#include "Components/TextRenderComponent.h"
#include "Engine/CollisionProfile.h"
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

FString ABDSMGameAsset::GetCaption() const { return Asset.IsEmpty() ? TEXT("no asset") : FPaths::GetCleanFilename(Asset); }

void ABDSMGameAsset::OnConstruction(const FTransform& Transform)
{
	Super::OnConstruction(Transform);
	const FVector Shown = Size.ComponentMax(FVector(1));
	Outline->SetRelativeLocation(Middle);
	Outline->SetBoxExtent(Shown / 2, false);
	Shape->SetRelativeLocation(Middle);
	Shape->SetRelativeScale3D(Shown / 100);
	Shape->SetCollisionProfileName(bSolid ? UCollisionProfile::BlockAll_ProfileName : UCollisionProfile::NoCollision_ProfileName);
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
	UTexture2D* Picture = IsTemplate() || IsRunningCommandlet() || !FBDSMGameContent::HasPreviewBox(Asset) ? nullptr : FBDSMGameContent::GetPreview(Asset);
	if (Picture && !Preview)
	{
		Preview = NewObject<UStaticMeshComponent>(this, NAME_None, RF_Transient);
		Preview->SetupAttachment(RootComponent);
		Preview->SetCollisionProfileName(UCollisionProfile::NoCollision_ProfileName);
		Preview->SetStaticMesh(FBDSMGameContent::GetPreviewBox());
		Preview->RegisterComponent();
	}
	if (Preview)
	{
		Preview->SetRelativeTransform(FTransform(FQuat::Identity, Middle, Size.ComponentMax(FVector(1)) / 100));
		Preview->SetVisibility(bShowBox && Picture);
		if (Picture)
		{
			UMaterialInstanceDynamic* Material = UMaterialInstanceDynamic::Create(FBDSMGameContent::GetPreviewMaterial(), Preview);
			Material->SetTextureParameterValue(TEXT("Preview"), Picture);
			Preview->SetMaterial(0, Material);
		}
	}
	Shape->SetVisibility(bShowBox && !Picture);
	Caption->SetVisibility(!Picture);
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

#include "BDSMMap.h"

#include "BDSMProject.h"
#include "BDSMActors.h"
#include "BDSMAssetList.h"
#include "BDSMBlueprint.h"
#include "BDSMMapLibrary.h"
#include "Components/BrushComponent.h"
#include "Components/DirectionalLightComponent.h"
#include "Components/InstancedStaticMeshComponent.h"
#include "Components/PointLightComponent.h"
#include "Components/ShapeComponent.h"
#include "Components/SkyAtmosphereComponent.h"
#include "Components/SkyLightComponent.h"
#include "Components/SpotLightComponent.h"
#include "Components/StaticMeshComponent.h"
#include "Engine/Level.h"
#include "Engine/LevelScriptActor.h"
#include "Engine/LevelScriptBlueprint.h"
#include "Engine/Brush.h"
#include "Engine/StaticMesh.h"
#include "Engine/World.h"
#include "ActorEditorUtils.h"
#include "Algo/AnyOf.h"
#include "EngineUtils.h"
#include "LandscapeComponent.h"
#include "LevelSequenceActor.h"
#include "BDSMGameContent.h"
#include "Materials/MaterialInterface.h"
#include "Misc/FileHelper.h"
#include "Policies/PrettyJsonPrintPolicy.h"
#include "StaticMeshCompiler.h"
#include "Serialization/JsonWriter.h"

namespace
{
	// The same limits as in BDSM: lua/shared/BDSM/map_file.lua and map_loader.lua.
	constexpr int32 MaxPieces = 5000, MaxAssets = 5000, MaxEntries = 1000, MaxNameLength = 64;
	constexpr int32 MaxThings = 100, MaxGates = 50, MaxGatePieces = 100, MaxButtonText = 40, MaxTitle = 40, MaxKeys = 5000;
	constexpr int64 MaxTriangles = 2000000, MaxSolidTriangles = 240000;
	constexpr double Farthest = 200000, LargestScale = 100, MaxIntensity = 1e7;

	const TCHAR* const LeftEvent = TEXT(".left"); // behind the name of a trigger; also in BDSMBlueprint.cpp
	const FString NotSolid = TEXT("NOCOL_"), NotVisible = TEXT("COL_");
	// Heights above the floor: of a zombie spawn in the game, and of the eyes of a player.
	constexpr double SpawnHeight = 100, EyeHeight = 160;

	bool IsNameLetter(TCHAR Letter)
	{
		return Letter < 128 && (FChar::IsAlnum(Letter) || Letter == '_' || Letter == '-' || Letter == '.');
	}

	bool IsName(const FString& Name)
	{
		if (Name.IsEmpty() || Name.Len() > MaxNameLength) return false;
		for (const TCHAR Letter : Name) if (!IsNameLetter(Letter)) return false;
		return true;
	}

	FString Number(double Value) { return FString::SanitizeFloat(FMath::RoundToDouble(Value * 1000) / 1000 + 0.0, 0); }

	FString List(double A, double B, double C) { return FString::Printf(TEXT("[%s, %s, %s]"), *Number(A), *Number(B), *Number(C)); }
	FString List(const FVector& Value) { return List(Value.X, Value.Y, Value.Z); }
	FString List(const FRotator& Value)
	{
		const FRotator Angles = Value.GetNormalized();
		return List(Angles.Pitch, Angles.Yaw, Angles.Roll);
	}

	// The game's lights count without a unit. For these, that is a sixteenth of the brightness.
	double IntensityOf(const ULightComponentBase* Light)
	{
		const UPointLightComponent* Point = Cast<UPointLightComponent>(Light);
		return Point && Point->bUseInverseSquaredFalloff ? Point->ComputeLightBrightness() / 16 : Light->Intensity;
	}

	FVector FloorOf(const AActor* Spawn) { return Spawn->GetActorLocation(); }

	bool IsInside(const FVector& Place, const ABDSMBox* Box)
	{
		const FVector Away = (Place - Box->GetActorLocation()).GetAbs(), Half = Box->GetSize() / 2;
		return Away.X <= Half.X && Away.Y <= Half.Y && Away.Z <= Half.Z;
	}

	bool IsLight(const UActorComponent* Component)
	{
		return Component->IsA<UDirectionalLightComponent>() || Component->IsA<UPointLightComponent>() || Component->IsA<USkyLightComponent>();
	}
}

bool BDSMIsGamePath(const FString& Path)
{
	if (!Path.StartsWith(TEXT("/Game/"), ESearchCase::CaseSensitive) || Path.Len() > 256 || Path.EndsWith(TEXT("/")) || Path.Contains(TEXT("//"))) return false;
	for (const TCHAR Letter : Path) if (Letter != '/' && (!IsNameLetter(Letter) || Letter == '.')) return false;
	return true;
}

bool BDSMCanMove(const AActor* Actor)
{
	if (Actor->IsA<ABDSMActor>()) return Actor->IsA<ABDSMGameAsset>() || Actor->IsA<ABDSMCharacter>();
	return Actor->FindComponentByClass<UStaticMeshComponent>() || Actor->FindComponentByClass<ULightComponentBase>();
}

// Actors with the tag "Gate" are a gate of their name, and those with "Gate:name" belong to that one.
FString BDSMGateOf(const AActor* Actor)
{
	for (const FName& Tag : Actor->Tags)
	{
		FString Text = Tag.ToString();
		if (Text.Equals(TEXT("Gate"), ESearchCase::IgnoreCase)) return Actor->GetActorLabel();
		if (Text.RemoveFromStart(TEXT("Gate:"))) return Text.TrimStartAndEnd();
	}
	return FString();
}

FString FBDSMMap::GroupOf(const AActor* Actor) const
{
	const FString Own = Objects.Contains(Actor) ? Actor->GetActorLabel() : BDSMGateOf(Actor);
	if (!Own.IsEmpty()) return Own;
	const AActor* Carrier = GetCarrier(Actor);
	return Carrier ? GroupOf(Carrier) : FString();
}

const AActor* FBDSMMap::GetCarrier(const AActor* Actor) const
{
	if (Pivots.IsEmpty()) return nullptr;
	for (const AActor* Above = Actor->GetAttachParentActor(); Above; Above = Above->GetAttachParentActor())
	{
		const FString Own = Objects.Contains(Above) ? Above->GetActorLabel() : BDSMGateOf(Above);
		// One that only opens or hides doesn't take others along.
		if (!Own.IsEmpty()) return Pivots.Contains(Own) ? Above : nullptr;
	}
	return nullptr;
}

const FString* FBDSMMap::GateOf(const AActor* Actor) const
{
	const FString Group = GroupOf(Actor);
	if (!Group.IsEmpty()) for (const TPair<FString, TArray<FString>>& One : Gates) if (One.Key == Group) return &One.Key;
	return nullptr;
}

FBDSMMap::FBDSMMap(UWorld* InWorld) : World(InWorld)
{
	TSet<const AActor*> Movers;
	if (const ULevelScriptBlueprint* Blueprint = World->PersistentLevel->GetLevelScriptBlueprint(true))
	{
		const FBDSMBlueprint Own(*Blueprint);
		Objects = Own.Objects;
		Movers = Own.Movers;
	}
	for (TActorIterator<ALevelSequenceActor> It(World); It; ++It)
	{
		FBDSMSequence& Own = Sequences.Emplace_GetRef(*It);
		for (const FBDSMSequence::FTrack& Track : Own.Tracks)
		{
			Movers.Add(Track.Actor);
			if (BDSMGateOf(Track.Actor).IsEmpty()) Objects.Add(Track.Actor);
		}
		for (const FString& One : Own.LeftOut) LeftOut.Emplace(*It, One + TEXT(". Only movements of meshes, game assets, characters and lights are exported"));
		if (Own.Tracks.IsEmpty()) LeftOut.Emplace(*It, TEXT("moves nothing that can be exported"));
		else if (It->PlaybackSettings.bAutoPlay) LeftOut.Emplace(*It, TEXT("is set to Auto Play, but only starts with the node Play Sequence"));
	}
	for (const AActor* Mover : Movers)
	{
		// A gate turns around the actor that it is named after, if there is one.
		const FString Group = Objects.Contains(Mover) ? Mover->GetActorLabel() : BDSMGateOf(Mover);
		const AActor*& Pivot = Pivots.FindOrAdd(Group, Mover);
		if (Mover->GetActorLabel() == Group) Pivot = Mover;
	}
	TArray<AActor*> Spawns;
	for (TActorIterator<AActor> It(World); It; ++It)
	{
		AActor* Actor = *It;
		if (ABDSMMapSettings* Own = Cast<ABDSMMapSettings>(Actor)) AllSettings.Add(Own);
		else if (Actor->IsA<ABDSMPlayerStart>()) Starts.Add(Actor);
		else if (Actor->IsA<ABDSMMarker>()) Markers.Add(Actor);
		else if (Actor->IsA<ABDSMZombieSpawn>()) Spawns.Add(Actor);
		else if (ABDSMZombieZone* Zone = Cast<ABDSMZombieZone>(Actor)) Zones.Add({ Zone, {} });
		else if (Actor->IsA<ABDSMWalkable>()) Walkable.Add(CastChecked<ABDSMBox>(Actor));
		else if (Actor->IsA<ABDSMTrigger>()) Triggers.Add(CastChecked<ABDSMBox>(Actor));
		else if (ABDSMButton* Button = Cast<ABDSMButton>(Actor)) Buttons.Add(Button);
		else if (ABDSMText* Text = Cast<ABDSMText>(Actor))
		{
			Texts.Add(Text);
			const FString Gate = GroupOf(Text);
			if (!Gate.IsEmpty()) Gates.FindOrAdd(Gate);
		}
		else if (Actor->IsA<ABDSMDoor>()) Doors.Add(Actor);
		else if (Actor->IsA<ABDSMWeaponBox>()) Boxes.Add(Actor);
		else if (ABDSMGameAsset* Asset = Cast<ABDSMGameAsset>(Actor))
		{
			Assets.Add(Asset);
			const FString Gate = GroupOf(Asset);
			if (!Gate.IsEmpty()) Gates.FindOrAdd(Gate);
		}
		else if (ABDSMCharacter* Character = Cast<ABDSMCharacter>(Actor))
		{
			Characters.Add(Character);
			const FString Gate = GroupOf(Character);
			if (!Gate.IsEmpty()) Gates.FindOrAdd(Gate);
		}
		else AddActor(Actor);
	}
	Settings = AllSettings.IsEmpty() ? nullptr : AllSettings[0];
	for (AActor* Spawn : Spawns)
	{
		FZone* Home = Zones.FindByPredicate([Spawn](const FZone& Zone) { return IsInside(FloorOf(Spawn) + FVector(0, 0, SpawnHeight), Zone.Actor); });
		if (Home) Home->Spawns.Add(Spawn);
		else Homeless.Add(Spawn);
	}
}

// Many of the game's meshes only have simple shapes, others only their exact one.
static bool IsBlocked(const UWorld* World, const FVector& From, const FVector& To)
{
	return World->LineTraceTestByChannel(From, To, ECC_Visibility, FCollisionQueryParams(SCENE_QUERY_STAT(BDSMCheck), true))
		|| World->LineTraceTestByChannel(From, To, ECC_Visibility, FCollisionQueryParams(SCENE_QUERY_STAT(BDSMCheck), false));
}

void FBDSMMap::AddActor(AActor* Actor)
{
	// The Level Blueprint is an actor too, and is translated instead.
	if (Actor->IsEditorOnly() || Actor->HasAnyFlags(RF_Transient) || Actor->IsA<ALevelScriptActor>() || Actor->IsA<ALevelSequenceActor>()) return;
	const ABrush* Brush = Cast<ABrush>(Actor);
	if (Brush && !Brush->IsVolumeBrush())
	{
		// Each level has one that the editor builds others with.
		if (!FActorEditorUtils::IsABuilderBrush(Actor)) LeftOut.Emplace(Actor, TEXT("is a brush; convert it to a static mesh"));
		return;
	}
	bool bUsed = false;
	FString Other;
	TInlineComponentArray<UActorComponent*> Components(Actor);
	for (UActorComponent* Component : Components)
	{
		if (Component->IsEditorOnly() || Component->IsVisualizationComponent()) continue;
		if (IsLight(Component))
		{
			ULightComponentBase* Light = CastChecked<ULightComponentBase>(Component);
			if (Light->IsVisible() && !Actor->IsHidden())
			{
				Lights.Add(Light);
				const FString Gate = GroupOf(Actor);
				if (!Gate.IsEmpty()) Gates.FindOrAdd(Gate);
			}
			bUsed = true;
		}
		else if (Component->IsA<USkyAtmosphereComponent>()) bUsed = true; // comes with the sky light
		else if (UPrimitiveComponent* Primitive = Cast<UPrimitiveComponent>(Component))
		{
			if (AddComponent(Primitive)) bUsed = true;
			else if (!Primitive->IsA<UShapeComponent>() && !Primitive->IsA<UBrushComponent>()) Other = Component->GetClass()->GetName();
		}
		else if (Component->IsA<ULightComponentBase>()) Other = Component->GetClass()->GetName();
	}
	if (!Other.IsEmpty()) LeftOut.Emplace(Actor, FString::Printf(TEXT("has a %s, which isn't exported"), *Other));
	else if (bUsed && Cast<UBlueprintGeneratedClass>(Actor->GetClass())) LeftOut.Emplace(Actor, TEXT("is a Blueprint; its logic isn't exported"));
	else if (!bUsed && Brush) LeftOut.Emplace(Actor, TEXT("is a volume, which isn't exported"));
	else if (!bUsed && Actor->GetClass()->GetName().Contains(TEXT("Fog"))) LeftOut.Emplace(Actor, TEXT("is fog, which isn't exported"));
}

bool FBDSMMap::AddComponent(UPrimitiveComponent* Component)
{
	const bool bVisible = Component->GetVisibleFlag() && !Component->bHiddenInGame && !Component->GetOwner()->IsHidden();
	const bool bSolid = CollisionEnabledHasQuery(Component->GetCollisionEnabled()) && Component->GetCollisionResponseToChannel(ECC_Pawn) == ECR_Block;
	const FTransform Transform = Component->GetComponentTransform();
	if (const ULandscapeComponent* Land = Cast<ULandscapeComponent>(Component))
	{
		// The collision of a landscape is a component of its own.
		AddPiece(Component, Transform, 2 * FMath::Square(int64(Land->ComponentSizeQuads)), bVisible, true);
		return true;
	}
	const UStaticMeshComponent* MeshComponent = Cast<UStaticMeshComponent>(Component);
	if (!MeshComponent) return false;
	const UStaticMesh* Mesh = MeshComponent->GetStaticMesh();
	if (!Mesh) return true;
	const int64 Triangles = Mesh->GetNumTriangles(0);
	if (const UInstancedStaticMeshComponent* Many = Cast<UInstancedStaticMeshComponent>(Component))
	{
		for (int32 Index = 0; Index < Many->GetInstanceCount(); ++Index)
		{
			FTransform Place;
			if (Many->GetInstanceTransform(Index, Place, true)) AddPiece(Component, Place, Triangles, bVisible, bSolid);
		}
	}
	else AddPiece(Component, Transform, Triangles, bVisible, bSolid);
	return true;
}

void FBDSMMap::AddPiece(UPrimitiveComponent* Component, const FTransform& Transform, int64 Triangles, bool bVisible, bool bSolid)
{
	const AActor* Owner = Component->GetOwner();
	FString Name = Owner->GetActorLabel();
	if (Component != Owner->GetRootComponent()) Name += TEXT("_") + Component->GetName();
	// The names that BDSM knows can also be used in the Outliner.
	if (Name.RemoveFromStart(NotSolid)) bSolid = false;
	else if (Name.RemoveFromStart(NotVisible)) bVisible = false;
	if (!bVisible && !bSolid) return;
	for (TCHAR& Letter : Name.GetCharArray()) if (Letter && (!IsNameLetter(Letter) || Letter == '.')) Letter = '_';
	Name = (bSolid ? bVisible ? FString() : NotVisible : NotSolid) + Name.Left(100);
	// Capital letters make no difference in the game, and neither do they in a set of texts.
	const FString Wanted = Name;
	for (int32 Next = 2; Names.Contains(Name); ++Next) Name = FString::Printf(TEXT("%s_%d"), *Wanted, Next);
	Names.Add(Name);
	const FString Gate = GroupOf(Owner);
	if (!Gate.IsEmpty()) Gates.FindOrAdd(Gate).Add(Name);
	Pieces.Add({ Component, Name, Transform, Triangles, bSolid, Gate });
}

TMap<FString, FString> FBDSMMap::GetGameMaterials(TArray<FBDSMProblem>* Problems) const
{
	TMap<FString, FString> Found;
	if (Settings) for (const FBDSMMaterial& One : Settings->Materials) if (One.Material) Found.Add(One.Material->GetName(), One.GameMaterial);
	const TSet<FString> Chosen = [&Found] { TSet<FString> Keys; Found.GetKeys(Keys); return Keys; }();
	for (const FBDSMPiece& Piece : Pieces)
	{
		for (int32 Index = 0; Index < Piece.Component->GetNumMaterials(); ++Index)
		{
			const UMaterialInterface* Material = Piece.Component->GetMaterial(Index);
			const UBDSMGameMaterial* Own = FBDSMGameContent::FindGameMaterial(Material);
			if (!Own || Chosen.Contains(Material->GetName())) continue;
			const FString& Path = Found.FindOrAdd(Material->GetName(), Own->Path);
			if (Path != Own->Path && Problems)
				Problems->Add({ true, FString::Printf(TEXT("uses %s, but the map already uses another material with this name: %s"), *Own->Path, *Path), Piece.Component->GetOwner() });
		}
	}
	return Found;
}

void FBDSMMap::Check(TArray<FBDSMProblem>& Problems) const
{
	auto Error = [&Problems](const FString& Text, AActor* Actor = nullptr) { Problems.Add({ true, Text, Actor }); };
	auto Warning = [&Problems](const FString& Text, AActor* Actor = nullptr) { Problems.Add({ false, Text, Actor }); };

	if (AllSettings.Num() != 1) Error(TEXT("The level needs exactly one BDSM Map Settings actor"), AllSettings.IsEmpty() ? nullptr : AllSettings[1]);
	if (Settings)
	{
		// Otherwise both come from mod.toml, which BDSM checks.
		const bool bOwn = BDSMProject::GetFolder().IsEmpty();
		bool bGood = !Settings->Id.IsEmpty() && Settings->Id.Len() <= MaxTitle && Settings->Id[0] != '-' && Settings->Id[0] != '_';
		for (const TCHAR Letter : Settings->Id) bGood &= Letter == '-' || Letter == '_' || FChar::IsDigit(Letter) || (Letter >= 'a' && Letter <= 'z');
		if (!bGood) Error(TEXT("The Id can have up to 40 lower case letters, digits, - and _, and starts with a letter or digit"), Settings);
		if (bOwn && (Settings->Title.TrimStartAndEnd().IsEmpty() || FTCHARToUTF8(*Settings->Title).Length() > MaxTitle)) Error(TEXT("The map needs a Title with up to 40 characters"), Settings);
		if (!IsName(Settings->Base)) Error(TEXT("Base must be the name of one of the game's maps, such as Asylum"), Settings);
		for (const FBDSMMaterial& One : Settings->Materials)
		{
			if (!One.Material) Error(TEXT("Materials has an entry without a material"), Settings);
			if (!BDSMIsGamePath(One.GameMaterial)) Error(FString::Printf(TEXT("'%s' is not the path of a game material"), *One.GameMaterial), Settings);
			else if (!FBDSMAssetList::Get().IsEmpty() && !FBDSMAssetList::Get().HasMaterial(One.GameMaterial))
				Warning(FString::Printf(TEXT("The asset list has no material %s"), *One.GameMaterial), Settings);
		}
	}

	auto CheckPlace = [&](AActor* Actor)
	{
		if (Actor->GetActorLocation().GetAbsMax() > Farthest) Error(TEXT("is more than 2 km from the centre of the map"), Actor);
	};
	auto CheckCount = [&](int32 Count, const TCHAR* What, int32 Most = MaxEntries)
	{
		if (Count > Most) Error(FString::Printf(TEXT("The map has %d %s; up to %d work"), Count, What, Most));
	};
	auto CheckName = [&](AActor* Actor)
	{
		if (!IsName(Actor->GetActorLabel())) Error(TEXT("needs a name with up to 64 letters, digits, dots, - and _"), Actor);
	};
	auto CheckBox = [&](ABDSMBox* Box)
	{
		CheckPlace(Box);
		if (!Box->GetActorRotation().IsNearlyZero(0.01)) Error(TEXT("is turned; boxes must be straight"), Box);
		const FVector Size = Box->GetSize();
		if (Size.GetMin() < 1 || Size.GetMax() > 2 * Farthest) Error(TEXT("is too small or too large"), Box);
	};

	if (Starts.IsEmpty()) Error(TEXT("The map has no BDSM Player Start"));
	CheckCount(Starts.Num(), TEXT("player starts"));
	CheckCount(GetGameMaterials(&Problems).Num(), TEXT("materials of the game"));
	// Unreal prepares meshes in the background. Until then, nothing can hit them.
	FStaticMeshCompilingManager::Get().FinishAllCompilation();
	auto HasFloor = [&](const FVector& Feet) { return IsBlocked(World, Feet + FVector(0, 0, 50), Feet - FVector(0, 0, 200)); };
	for (AActor* Start : Starts)
	{
		CheckPlace(Start);
		if (!HasFloor(Start->GetActorLocation())) Warning(TEXT("has no floor below it"), Start);
	}

	TMap<FString, AActor*> Known;
	CheckCount(Markers.Num(), TEXT("markers"));
	for (AActor* Marker : Markers)
	{
		CheckPlace(Marker);
		CheckName(Marker);
		if (Known.Contains(Marker->GetActorLabel())) Error(TEXT("has the same name as another marker"), Marker);
		Known.Add(Marker->GetActorLabel(), Marker);
	}
	CheckCount(Triggers.Num(), TEXT("triggers"));
	auto CheckGate = [&](const FString& Gate, AActor* Actor)
	{
		// The game sees capital letters here.
		const bool bKnown = Gate.IsEmpty() || Algo::AnyOf(Gates, [&Gate](const auto& One) { return One.Key.Equals(Gate, ESearchCase::CaseSensitive); });
		if (!bKnown) Error(FString::Printf(TEXT("opens the gate '%s', which the map doesn't have. Give an actor the tag Gate:%s"), *Gate, *Gate), Actor);
	};
	for (ABDSMBox* Trigger : Triggers)
	{
		CheckBox(Trigger);
		if (!IsName(Trigger->GetActorLabel() + LeftEvent)) Error(TEXT("needs a name with up to 59 letters, digits, dots, - and _"), Trigger);
		CheckGate(CastChecked<ABDSMTrigger>(Trigger)->OpensGate, Trigger);
	}
	auto CheckText = [&](const FString& Text, AActor* Actor)
	{
		const bool bOneLine = !Algo::AnyOf(Text.GetCharArray(), [](TCHAR Letter) { return Letter && (Letter < 32 || Letter == 127); });
		if (Text.TrimStartAndEnd().IsEmpty() || !bOneLine || FTCHARToUTF8(*Text).Length() > MaxButtonText) Error(TEXT("needs a text with up to 40 characters, in one line"), Actor);
	};
	CheckCount(Texts.Num(), TEXT("texts"), MaxThings);
	Known.Empty();
	for (ABDSMText* Text : Texts)
	{
		CheckPlace(Text);
		CheckName(Text);
		CheckText(Text->Text, Text);
		if (Text->Size < 1 || Text->Size > 1000) Error(TEXT("needs a size from 1 to 1000"), Text);
		if (Known.Contains(Text->GetActorLabel())) Error(TEXT("has the same name as another text"), Text);
		Known.Add(Text->GetActorLabel(), Text);
	}
	CheckCount(Buttons.Num(), TEXT("buttons"), MaxThings);
	for (ABDSMButton* Button : Buttons)
	{
		CheckPlace(Button);
		CheckName(Button);
		CheckGate(Button->OpensGate, Button);
		CheckText(Button->Text, Button);
	}
	CheckCount(Doors.Num(), TEXT("zombie doors"), MaxThings);
	CheckCount(Boxes.Num(), TEXT("weapon boxes"), MaxThings);
	for (const TArray<AActor*>* Things : { &Doors, &Boxes })
	{
		for (AActor* Thing : *Things)
		{
			CheckPlace(Thing);
			if (!FMath::IsNearlyZero(Thing->GetActorRotation().Pitch, 0.1) || !FMath::IsNearlyZero(Thing->GetActorRotation().Roll, 0.1))
				Warning(TEXT("is tilted; it will be upright in the game"), Thing);
			if (!Thing->GetActorScale3D().Equals(FVector::OneVector, 0.01)) Warning(TEXT("is scaled; it will have its normal size in the game"), Thing);
		}
	}
	CheckCount(Gates.Num(), TEXT("gates and objects that are hidden, shown or moved"), MaxGates);
	// Everything with this name would be hidden together.
	TMap<FString, const AActor*> Groups;
	for (const AActor* Object : Objects)
	{
		AActor* Actor = const_cast<AActor*>(Object);
		CheckName(Actor);
		bool bTaken = Groups.Contains(Object->GetActorLabel());
		for (TActorIterator<AActor> It(World); It && !bTaken; ++It) bTaken = BDSMGateOf(*It) == Object->GetActorLabel();
		if (bTaken) Error(TEXT("is hidden, shown or moved, and needs a name that no other such object or gate has"), Actor);
		Groups.Add(Object->GetActorLabel(), Object);
	}
	for (const TPair<FString, const AActor*>& One : Pivots) CheckPlace(const_cast<AActor*>(One.Value));
	for (TActorIterator<AActor> It(World); It && !Pivots.IsEmpty(); ++It)
	{
		const AActor* Carrier = GetCarrier(*It);
		if (!Carrier) continue;
		const bool bFixed = It->IsA<ABDSMActor>() && !It->IsA<ABDSMButton>() && !It->IsA<ABDSMText>() && !BDSMCanMove(*It);
		if (bFixed || GroupOf(*It) != GroupOf(Carrier))
			Warning(FString::Printf(TEXT("is attached to %s, which moves, but does not move along: %s"), *Carrier->GetActorLabel(),
				bFixed ? TEXT("only meshes, game assets, characters, lights, buttons and texts do") : TEXT("it belongs to a gate, or the Level Blueprint or a Level Sequence uses it")), *It);
	}
	CheckCount(Sequences.Num(), TEXT("Level Sequences"), MaxGates);
	TSet<FString> Titles;
	for (const FBDSMSequence& One : Sequences)
	{
		if (One.Tracks.IsEmpty()) continue;
		bool bKnown;
		CheckName(One.Actor);
		Titles.Add(One.Actor->GetActorLabel(), &bKnown);
		if (bKnown) Error(TEXT("has the same name as another Level Sequence"), One.Actor);
		if (One.Seconds < 0.01 || One.Seconds > 3600) Error(TEXT("must take up to an hour"), One.Actor);
		TSet<FString> Moved;
		for (const FBDSMSequence::FTrack& Track : One.Tracks)
		{
			Moved.Add(GroupOf(Track.Actor), &bKnown);
			if (bKnown) Error(FString::Printf(TEXT("moves %s twice, or two actors of the same gate"), *Track.Actor->GetActorLabel()), One.Actor);
			if (Track.Keys.Num() > MaxKeys) Error(FString::Printf(TEXT("has too many movements of %s; make it shorter"), *Track.Actor->GetActorLabel()), One.Actor);
			if (Algo::AnyOf(Track.Keys, [](const FBDSMSequence::FKey& Key) { return Key.Offset.GetAbsMax() > 2 * Farthest; }))
				Error(FString::Printf(TEXT("moves %s more than 4 km away"), *Track.Actor->GetActorLabel()), One.Actor);
			if (GetCarrier(Track.Actor)) Warning(FString::Printf(TEXT("moves %s, which is attached to something that moves too; the game adds only the movement of the sequence"), *Track.Actor->GetActorLabel()), One.Actor);
		}
	}
	for (const TPair<FString, TArray<FString>>& Gate : Gates)
	{
		if (!IsName(Gate.Key)) Error(FString::Printf(TEXT("The gate '%s' needs a name with up to 64 letters, digits, dots, - and _"), *Gate.Key));
		CheckCount(Gate.Value.Num(), *FString::Printf(TEXT("pieces in the gate '%s'"), *Gate.Key), MaxGatePieces);
	}
	CheckCount(Walkable.Num(), TEXT("walkable boxes"));
	for (ABDSMBox* One : Walkable) CheckBox(One);
	CheckCount(Zones.Num(), TEXT("zombie zones"));
	Known.Reset();
	for (const FZone& Zone : Zones)
	{
		CheckBox(Zone.Actor);
		CheckName(Zone.Actor);
		if (Known.Contains(Zone.Actor->GetActorLabel())) Error(TEXT("has the same name as another zone"), Zone.Actor);
		Known.Add(Zone.Actor->GetActorLabel(), Zone.Actor);
		if (Zone.Spawns.IsEmpty()) Error(TEXT("has no zombie spawn in it"), Zone.Actor);
		CheckCount(Zone.Spawns.Num(), TEXT("zombie spawns in one zone"));
		for (AActor* Spawn : Zone.Spawns)
		{
			CheckPlace(Spawn);
			if (!HasFloor(FloorOf(Spawn))) Warning(TEXT("has no floor below it"), Spawn);
		}
	}
	for (AActor* Spawn : Homeless) Error(TEXT("is not in a zombie zone; the box must also have the 1 m above the floor"), Spawn);
	if (!Starts.IsEmpty()) CheckSight(Problems);

	if (Pieces.IsEmpty() && Assets.IsEmpty()) Error(TEXT("The map has no meshes"));
	if (Pieces.Num() > MaxPieces) Error(FString::Printf(TEXT("The map has %d pieces; up to %d work. Merge some of them."), Pieces.Num(), MaxPieces));
	int64 Total = 0;
	TSet<const UStaticMesh*> Nanite;
	for (const FBDSMPiece& Piece : Pieces)
	{
		Total += Piece.Triangles;
		AActor* Owner = Piece.Component->GetOwner();
		if (Piece.bSolid && Piece.Triangles > MaxSolidTriangles)
			Warning(FString::Printf(TEXT("has %lld triangles and will not be solid; up to %lld work"), Piece.Triangles, MaxSolidTriangles), Owner);
		const UStaticMeshComponent* Component = Cast<UStaticMeshComponent>(Piece.Component);
		const UStaticMesh* Mesh = Component ? Component->GetStaticMesh() : nullptr;
		if (Mesh && Mesh->IsNaniteEnabled() && !Nanite.Contains(Mesh))
		{
			Nanite.Add(Mesh);
			Warning(FString::Printf(TEXT("uses Nanite in %s; the simpler fallback mesh is exported"), *Mesh->GetName()), Owner);
		}
	}
	if (Total > MaxTriangles) Error(FString::Printf(TEXT("The map has %lld triangles; up to %lld work"), Total, MaxTriangles));

	int64 Count = 0;
	for (const ABDSMGameAsset* Asset : Assets) Count += Asset->GetCount();
	if (Count > MaxAssets) Error(FString::Printf(TEXT("The map has %lld game assets; up to %d work"), Count, MaxAssets));
	for (ABDSMGameAsset* Asset : Assets)
	{
		CheckPlace(Asset);
		if (Asset->GetCount() > 1 && Asset->GetActorTransform().TransformPosition(Asset->GetPlaces().Last()).GetAbsMax() > Farthest) Error(TEXT("repeats to more than 2 km from the centre of the map"), Asset);
		if (!BDSMIsGamePath(Asset->Asset)) Error(TEXT("has no asset; choose one in the BDSM DevKit window"), Asset);
		else if (!FBDSMAssetList::Get().IsEmpty())
		{
			const FBDSMMeshInfo* Mesh = FBDSMAssetList::Get().FindMesh(Asset->Asset);
			if (!Mesh) Warning(FString::Printf(TEXT("The asset list has no %s"), *Asset->Asset), Asset);
			else if (Asset->bSolid && !Mesh->bSolid) Warning(TEXT("is set to solid, but this mesh has no collision"), Asset);
		}
		const FVector Scale = Asset->GetActorScale3D().GetAbs();
		if (Scale.GetMin() < 0.001 || Scale.GetMax() > LargestScale) Error(TEXT("has a scale of 0 or of more than 100"), Asset);
	}

	CheckCount(Characters.Num(), TEXT("characters"), MaxThings);
	Known.Reset();
	for (ABDSMCharacter* Character : Characters)
	{
		const FBDSMAssetList& List = FBDSMAssetList::Get();
		CheckPlace(Character);
		CheckName(Character);
		if (Known.Contains(Character->GetActorLabel())) Error(TEXT("has the same name as another character"), Character);
		Known.Add(Character->GetActorLabel(), Character);
		if (!BDSMIsGamePath(Character->Mesh)) Error(TEXT("has no mesh; choose one in its details"), Character);
		else if (!List.Characters.IsEmpty() && List.GetSkeleton(Character->Mesh).IsEmpty()) Warning(FString::Printf(TEXT("The asset list has no %s"), *Character->Mesh), Character);
		if (!Character->Animation.IsEmpty() && !BDSMIsGamePath(Character->Animation)) Error(TEXT("needs the path of one of the game's animations"), Character);
		else if (!Character->Animation.IsEmpty() && !List.Animations.IsEmpty() && List.GetSkeleton(Character->Animation) != List.GetSkeleton(Character->Mesh))
			Error(FString::Printf(TEXT("can't play %s, which is for another skeleton"), *Character->Animation), Character);
		const FVector Scale = Character->GetActorScale3D();
		if (Scale.GetMin() < 0.01 || Scale.GetMax() > LargestScale) Error(TEXT("must have a scale from 0.01 to 100"), Character);
	}

	int32 Skies = 0;
	CheckCount(Lights.Num(), TEXT("lights"));
	for (const ULightComponentBase* Light : Lights)
	{
		if (Light->IsA<USkyLightComponent>() && ++Skies == 2) Error(TEXT("The map can have only one sky light"), Light->GetOwner());
		if (IntensityOf(Light) > MaxIntensity) Error(TEXT("is too bright"), Light->GetOwner());
		const UPointLightComponent* Point = Cast<UPointLightComponent>(Light);
		if (Point && Point->GetComponentLocation().GetAbsMax() > Farthest) Error(TEXT("is more than 2 km from the centre of the map"), Light->GetOwner());
		if (Point && !Point->bUseInverseSquaredFalloff) Warning(TEXT("will look different, because Inverse Squared Falloff is off"), Light->GetOwner());
	}
	if (Lights.IsEmpty() && Settings && Settings->bHideBase) Warning(TEXT("The map has no lights and will be dark"));
	for (const TPair<AActor*, FString>& One : LeftOut) Warning(One.Value, One.Key);
}

void FBDSMMap::CheckSight(TArray<FBDSMProblem>& Problems) const
{
	for (const FZone& Zone : Zones)
	{
		int32 Seen = 0;
		for (AActor* Spawn : Zone.Spawns)
		{
			bool bSeen = false;
			for (const AActor* Start : Starts) bSeen |= !IsBlocked(World, Start->GetActorLocation() + FVector(0, 0, EyeHeight), FloorOf(Spawn) + FVector(0, 0, SpawnHeight));
			Seen += bSeen;
		}
		if (Seen > 0 && Seen == Zone.Spawns.Num())
			Problems.Add({ false, TEXT("has no zombie spawn that is hidden from the player starts; no zombies appear while a player can see all of them"), Zone.Actor });
	}
}

bool FBDSMMap::WriteJson(const FString& File) const
{
	FString Text;
	const TSharedRef<TJsonWriter<>> Json = TJsonWriterFactory<>::Create(&Text);
	Json->WriteObjectStart();
	Json->WriteValue(TEXT("format"), 1);
	Json->WriteValue(TEXT("hide_base"), Settings->bHideBase);
	auto Place = [&Json](const FVector& Where) { Json->WriteRawJSONValue(TEXT("place"), List(Where)); };
	auto Name = [&Json](const AActor* Actor) { Json->WriteValue(TEXT("name"), Actor->GetActorLabel()); };
	auto Box = [&](const ABDSMBox* One)
	{
		Place(One->GetActorLocation());
		Json->WriteRawJSONValue(TEXT("size"), List(One->GetSize()));
	};
	auto Each = [&Json](const TCHAR* Key, const auto& All, auto Write)
	{
		if (All.IsEmpty()) return;
		Json->WriteArrayStart(Key);
		for (const auto& One : All)
		{
			Json->WriteObjectStart();
			Write(One);
			Json->WriteObjectEnd();
		}
		Json->WriteArrayEnd();
	};
	Each(TEXT("starts"), Starts, [&](const AActor* Start)
	{
		Place(Start->GetActorLocation());
		Json->WriteRawJSONValue(TEXT("yaw"), Number(Start->GetActorRotation().Yaw));
	});
	Each(TEXT("zones"), Zones, [&](const FZone& Zone)
	{
		Name(Zone.Actor);
		Box(Zone.Actor);
		Json->WriteArrayStart(TEXT("spawns"));
		for (const AActor* Spawn : Zone.Spawns) Json->WriteRawJSONValue(List(FloorOf(Spawn) + FVector(0, 0, SpawnHeight)));
		Json->WriteArrayEnd();
	});
	Each(TEXT("walkable"), Walkable, Box);
	Each(TEXT("lights"), Lights, [&](const ULightComponentBase* Light)
	{
		const USpotLightComponent* Spot = Cast<USpotLightComponent>(Light);
		const UPointLightComponent* Point = Cast<UPointLightComponent>(Light);
		const ULightComponent* Direct = Cast<ULightComponent>(Light);
		Json->WriteValue(TEXT("type"), Spot ? TEXT("spot") : Point ? TEXT("point") : Direct ? TEXT("directional") : TEXT("sky"));
		FLinearColor Colour = Light->GetLightColor();
		if (Direct && Direct->bUseTemperature) Colour *= Direct->GetColorTemperature();
		const float Strongest = FMath::Max(1.f, Colour.GetMax());
		Colour /= Strongest;
		Json->WriteRawJSONValue(TEXT("colour"), List(Colour.R, Colour.G, Colour.B));
		Json->WriteRawJSONValue(TEXT("intensity"), Number(IntensityOf(Light) * Strongest));
		if (Direct) Json->WriteValue(TEXT("shadows"), bool(Light->CastShadows));
		if (const FString* Gate = GateOf(Light->GetOwner())) Json->WriteValue(TEXT("gate"), *Gate);
		if (Point)
		{
			Place(Light->GetComponentLocation());
			Json->WriteRawJSONValue(TEXT("radius"), Number(FMath::Clamp(Point->AttenuationRadius, 1.f, 100000.f)));
		}
		if (Direct && (Spot || !Point)) Json->WriteRawJSONValue(TEXT("rotation"), List(Light->GetComponentRotation()));
		if (Spot)
		{
			Json->WriteRawJSONValue(TEXT("outer"), Number(FMath::Clamp(Spot->OuterConeAngle, 1.f, 80.f)));
			Json->WriteRawJSONValue(TEXT("inner"), Number(FMath::Clamp(Spot->InnerConeAngle, 0.f, 80.f)));
		}
	});
	Each(TEXT("markers"), Markers, [&](const AActor* Marker)
	{
		Name(Marker);
		Place(Marker->GetActorLocation());
		Json->WriteRawJSONValue(TEXT("yaw"), Number(Marker->GetActorRotation().Yaw));
	});
	Each(TEXT("triggers"), Triggers, [&](const ABDSMBox* Trigger)
	{
		Json->WriteValue(TEXT("event"), Trigger->GetActorLabel());
		Json->WriteValue(TEXT("left"), Trigger->GetActorLabel() + LeftEvent);
		Box(Trigger);
		const ABDSMTrigger* Own = CastChecked<ABDSMTrigger>(Trigger);
		Json->WriteValue(TEXT("once"), Own->bOnce);
		if (!Own->OpensGate.IsEmpty()) Json->WriteValue(TEXT("opens"), Own->OpensGate);
	});
	Each(TEXT("buttons"), Buttons, [&](const ABDSMButton* Button)
	{
		Json->WriteValue(TEXT("event"), Button->GetActorLabel());
		Json->WriteValue(TEXT("text"), Button->Text);
		Place(Button->GetActorLocation());
		Json->WriteValue(TEXT("once"), Button->bOnce);
		if (const AActor* Carrier = GetCarrier(Button)) Json->WriteValue(TEXT("gate"), GroupOf(Carrier));
		if (!Button->OpensGate.IsEmpty()) Json->WriteValue(TEXT("opens"), Button->OpensGate);
	});
	Each(TEXT("texts"), Texts, [&](const ABDSMText* Text)
	{
		Name(Text);
		Json->WriteValue(TEXT("text"), Text->Text);
		Place(Text->GetActorLocation());
		Json->WriteRawJSONValue(TEXT("rotation"), List(Text->GetActorRotation()));
		Json->WriteRawJSONValue(TEXT("size"), Number(Text->Size));
		// The same bytes as in Unreal: BDSM multiplies by 255.
		Json->WriteRawJSONValue(TEXT("colour"), List(Text->Colour.R / 255.0, Text->Colour.G / 255.0, Text->Colour.B / 255.0));
		if (const FString* Gate = GateOf(Text)) Json->WriteValue(TEXT("gate"), *Gate);
	});
	auto Thing = [&](const AActor* One)
	{
		Place(One->GetActorLocation());
		Json->WriteRawJSONValue(TEXT("yaw"), Number(One->GetActorRotation().Yaw));
	};
	Each(TEXT("doors"), Doors, Thing);
	Each(TEXT("boxes"), Boxes, [&](const AActor* Box)
	{
		Thing(Box);
		Json->WriteValue(TEXT("loadout"), CastChecked<ABDSMWeaponBox>(Box)->bLoadout);
	});
	Each(TEXT("gates"), Gates, [&](const TPair<FString, TArray<FString>>& Gate)
	{
		Json->WriteValue(TEXT("name"), Gate.Key);
		if (!Gate.Value.IsEmpty()) Json->WriteValue(TEXT("pieces"), Gate.Value);
		if (const AActor* const* Pivot = Pivots.Find(Gate.Key)) Json->WriteRawJSONValue(TEXT("pivot"), List((*Pivot)->GetActorLocation()));
	});
	TArray<TPair<const ABDSMGameAsset*, FVector>> Meshes;
	for (const ABDSMGameAsset* Asset : Assets)
		for (const FVector& One : Asset->GetPlaces()) Meshes.Emplace(Asset, Asset->GetActorTransform().TransformPosition(One));
	Each(TEXT("assets"), Meshes, [&](const TPair<const ABDSMGameAsset*, FVector>& Mesh)
	{
		const ABDSMGameAsset* Asset = Mesh.Key;
		Json->WriteValue(TEXT("asset"), Asset->Asset);
		Place(Mesh.Value);
		Json->WriteRawJSONValue(TEXT("rotation"), List(Asset->GetActorRotation()));
		Json->WriteRawJSONValue(TEXT("scale"), List(Asset->GetActorScale3D()));
		Json->WriteValue(TEXT("solid"), Asset->bSolid);
		if (const FString* Gate = GateOf(Asset)) Json->WriteValue(TEXT("gate"), *Gate);
	});
	Each(TEXT("characters"), Characters, [&](const ABDSMCharacter* Character)
	{
		Name(Character);
		Json->WriteValue(TEXT("mesh"), Character->Mesh);
		if (!Character->Animation.IsEmpty()) Json->WriteValue(TEXT("animation"), Character->Animation);
		Json->WriteValue(TEXT("loop"), Character->bLoop);
		Place(Character->GetActorLocation());
		Json->WriteRawJSONValue(TEXT("rotation"), List(Character->GetActorRotation()));
		Json->WriteRawJSONValue(TEXT("scale"), List(Character->GetActorScale3D()));
		if (const FString* Gate = GateOf(Character)) Json->WriteValue(TEXT("gate"), *Gate);
	});
	Each(TEXT("sequences"), Sequences.FilterByPredicate([](const FBDSMSequence& One) { return !One.Tracks.IsEmpty(); }), [&](const FBDSMSequence& One)
	{
		Name(One.Actor);
		Json->WriteRawJSONValue(TEXT("seconds"), Number(One.Seconds));
		Json->WriteArrayStart(TEXT("tracks"));
		for (const FBDSMSequence::FTrack& Track : One.Tracks)
		{
			TArray<FString> Keys;
			const AActor* const* Pivot = Pivots.Find(GroupOf(Track.Actor));
			// From the actor to what its gate turns around, if that is another one.
			const FVector Arm = Pivot ? (*Pivot)->GetActorLocation() - Track.Actor->GetActorLocation() : FVector::ZeroVector;
			for (const FBDSMSequence::FKey& Key : Track.Keys)
			{
				const FString Offset = List(Key.Offset + Key.Turn.RotateVector(Arm) - Arm), Turn = List(Key.Turn);
				Keys.Add(FString::Printf(TEXT("[%s, %s, %s]"), *Number(Key.Time), *Offset.Mid(1, Offset.Len() - 2), *Turn.Mid(1, Turn.Len() - 2)));
			}
			Json->WriteObjectStart();
			if (const FString* Gate = GateOf(Track.Actor)) Json->WriteValue(TEXT("gate"), *Gate);
			Json->WriteRawJSONValue(TEXT("keys"), TEXT("[") + FString::Join(Keys, TEXT(", ")) + TEXT("]"));
			Json->WriteObjectEnd();
		}
		Json->WriteArrayEnd();
	});
	Each(TEXT("materials"), GetGameMaterials(), [&](const TPair<FString, FString>& One)
	{
		Json->WriteValue(TEXT("name"), One.Key);
		Json->WriteValue(TEXT("asset"), One.Value);
	});
	Json->WriteObjectEnd();
	Json->Close();
	return FFileHelper::SaveStringToFile(Text + TEXT("\n"), *File, FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM);
}

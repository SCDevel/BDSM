#include "BDSMMapLibrary.h"

#include "BDSMActors.h"
#include "BDSMBlueprint.h"
#include "BDSMGameSounds.h"
#include "BDSMLaunch.h"
#include "BDSMMap.h"
#include "BDSMNodes.h"
#include "BDSMProject.h"
#include "EdGraph/EdGraphNode.h"
#include "Editor.h"
#include "LevelEditorViewport.h"
#include "Engine/Level.h"
#include "Engine/LevelScriptBlueprint.h"
#include "HAL/FileManager.h"
#include "Kismet2/KismetEditorUtilities.h"
#include "Misc/FileHelper.h"
#include "Misc/Paths.h"

static UWorld* GetLevel() { return GEditor ? GEditor->GetEditorWorldContext().World() : nullptr; }

static bool HasErrors(const TArray<FBDSMProblem>& Problems)
{
	return Problems.ContainsByPredicate([](const FBDSMProblem& One) { return One.bError; });
}

// The script of the Level Blueprint, or empty if the level has none.
static FString TranslateBlueprint(UWorld* World, TArray<FBDSMProblem>& Problems, TSet<FString>* Sounds = nullptr)
{
	ULevelScriptBlueprint* Blueprint = World->PersistentLevel->GetLevelScriptBlueprint(true);
	if (!Blueprint) return FString();
	// The values of the variables are those of the compiled Blueprint.
	if (!Blueprint->IsUpToDate()) FKismetEditorUtilities::CompileBlueprint(Blueprint, EBlueprintCompileOptions::SkipGarbageCollection);
	const FBDSMBlueprint Own(*Blueprint);
	for (const FBDSMNodeProblem& One : Own.Problems)
	{
		const FString Title = One.Node ? One.Node->GetNodeTitle(ENodeTitleType::ListView).ToString() : FString();
		Problems.Add({ true, FString::Printf(TEXT("Level Blueprint: '%s' %s"), *Title, *One.Text), nullptr, One.Node });
	}
	if (Own.Problems.IsEmpty() && Blueprint->Status == BS_Error) Problems.Add({ true, TEXT("The Level Blueprint has errors. Compile it to see them"), nullptr });
	if (Sounds) *Sounds = Own.Sounds;
	return Own.MakeScript();
}

TArray<FBDSMProblem> UBDSMMapLibrary::CheckMap()
{
	TArray<FBDSMProblem> Problems;
	if (UWorld* World = GetLevel())
	{
		FBDSMMap(World).Check(Problems);
		TranslateBlueprint(World, Problems);
	}
	return Problems;
}

FString UBDSMMapLibrary::GetDefaultModFolder()
{
	return BDSMProject::GetFolder();
}

FText UBDSMMapLibrary::LaunchMap()
{
	return BDSMLaunch::Launch([](bool bStarted) { UE_LOG(LogTemp, Display, TEXT("BDSM: %s"), bStarted ? TEXT("Bodycam closed") : TEXT("Bodycam was not started")); });
}

// The sounds that the Level Blueprint plays go with the map. Those of an earlier export are removed.
static bool CopySounds(const FString& Folder, const TSet<FString>& Sounds)
{
	IFileManager& Files = IFileManager::Get();
	TArray<FString> Old;
	Files.FindFiles(Old, *(Folder / TEXT("*.wav")), true, false);
	for (const FString& Name : Old) if (!Sounds.Contains(Name) && !Files.Delete(*(Folder / Name))) return false;
	for (const FString& Name : Sounds)
	{
		if (BDSMIsGamePath(Name)) continue; // every player has it
		if (Files.Copy(*(Folder / Name), *(FPaths::ProjectDir() / TEXT("Sounds") / Name)) != COPY_OK) return false;
	}
	return true;
}

// As text for Lua and TOML, which have the same rules for these letters.
static FString Quoted(const FString& Text)
{
	FString Safe;
	for (const TCHAR Letter : Text)
	{
		if (Letter == '"' || Letter == '\\') Safe += '\\';
		Safe += Letter < 32 ? TCHAR(' ') : Letter;
	}
	return TEXT("\"") + Safe + TEXT("\"");
}

static FString MakeManifest(const ABDSMMapSettings& Settings)
{
	return FString::Printf(TEXT("id = %s\nname = %s\nversion = \"0.1.0\"\nside = \"required\"\nfiles = [\"map\"]\n"), *Quoted(Settings.Id), *Quoted(Settings.Title));
}

static FString MakeScript(const ABDSMMapSettings& Settings)
{
	const FString Id = Quoted(Settings.Id);
	return FString::Printf(TEXT("local BDSM = require(\"BDSM\")\n\n")
		TEXT("local map = BDSM.add_map(%s, { id = %s, name = %s, base = %s, folder = \"map\" })\n\n")
		TEXT("-- What the Level Blueprint does. Each export writes blueprint.lua again.\nrequire(\"blueprint\")(map)\n"),
		*Id, *Id, *Quoted(Settings.Title), *Quoted(Settings.Base));
}

bool UBDSMMapLibrary::ExportMap(const FString& ModFolder, TArray<FBDSMProblem>& Problems)
{
	Problems.Reset();
	auto Fail = [&Problems](const FString& Text) { Problems.Add({ true, Text, nullptr }); return false; };
	UWorld* World = GetLevel();
	if (!World) return Fail(TEXT("No level is open"));
	const FBDSMMap Map(World);
	Map.Check(Problems);
	TSet<FString> Sounds;
	const FString Script = TranslateBlueprint(World, Problems, &Sounds);
	if (HasErrors(Problems)) return false;
	const FString Folder = ModFolder.IsEmpty() ? GetDefaultModFolder() : FPaths::ConvertRelativePathToFull(ModFolder);
	if (Folder.IsEmpty()) return Fail(TEXT("This is not a project from BDSM. Make one on the DEVKIT page of the game"));

	IFileManager& Files = IFileManager::Get();
	if (!Files.MakeDirectory(*(Folder / TEXT("map")), true) || !Files.MakeDirectory(*(Folder / TEXT("Scripts")), true))
		return Fail(TEXT("The folder can't be made: ") + Folder);
	if (!Map.WriteModel(Folder / TEXT("map/map.glb"), Problems)) return HasErrors(Problems) ? false : Fail(TEXT("map.glb can't be written"));
	if (!Map.WriteJson(Folder / TEXT("map/map.json"))) return Fail(TEXT("map.json can't be written"));
	if (!CopySounds(Folder / TEXT("map/sounds"), Sounds)) return Fail(TEXT("The sounds can't be copied to map/sounds"));
	const FString Logic = Script.IsEmpty() ? FString(TEXT("-- Made by BDSM DevKit: the level has no Level Blueprint.\nreturn function() end\n")) : Script;
	if (!FFileHelper::SaveStringToFile(Logic, *(Folder / TEXT("Scripts/blueprint.lua")), FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM))
		return Fail(TEXT("blueprint.lua can't be written"));
	// These belong to the author from now on.
	auto AddNew = [&](const TCHAR* Name, const FString& Text)
	{
		return Files.FileExists(*(Folder / Name)) || FFileHelper::SaveStringToFile(Text, *(Folder / Name), FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM);
	};
	if (!AddNew(TEXT("mod.toml"), MakeManifest(*Map.Settings)) || !AddNew(TEXT("Scripts/main.lua"), MakeScript(*Map.Settings)))
		return Fail(TEXT("The mod's files can't be written"));
	FString Main;
	if (!Script.IsEmpty() && FFileHelper::LoadFileToString(Main, *(Folder / TEXT("Scripts/main.lua"))) && !Main.Contains(TEXT("blueprint")))
	{
		Problems.Add({ false, TEXT("Scripts/main.lua doesn't load the Level Blueprint. Write \"local map = \" before BDSM.add_map, and add this line below it: require(\"blueprint\")(map)"), nullptr });
	}
	return !HasErrors(Problems);
}

void UBDSMMapLibrary::ShowCollision(bool bShow)
{
	for (FLevelEditorViewportClient* View : GEditor->GetLevelViewportClients())
	{
		if (!View->IsPerspective() || (View->GetViewMode() == VMI_CollisionPawn) == bShow) continue;
		View->SetViewMode(bShow ? VMI_CollisionPawn : VMI_Lit);
		View->Invalidate();
	}
}

bool UBDSMMapLibrary::IsCollisionShown()
{
	return GEditor && GEditor->GetLevelViewportClients().ContainsByPredicate([](const FLevelEditorViewportClient* View) { return View->IsPerspective() && View->GetViewMode() == VMI_CollisionPawn; });
}

TArray<FBDSMMeshInfo> UBDSMMapLibrary::FindGameMeshes(const FString& Words, int32 Limit)
{
	TArray<FString> Parts;
	Words.ParseIntoArrayWS(Parts);
	TArray<FBDSMMeshInfo> Found;
	for (const TSharedPtr<FBDSMMeshInfo>& Mesh : FBDSMAssetList::Get().Meshes)
	{
		if (Found.Num() >= Limit) break;
		if (!Parts.ContainsByPredicate([&Mesh](const FString& Word) { return !Mesh->Path.Contains(Word); })) Found.Add(*Mesh);
	}
	return Found;
}

TArray<FString> UBDSMMapLibrary::GetGameAnimations() { return FBDSMAssetList::Get().Animations; }

TArray<FString> UBDSMMapLibrary::GetSounds()
{
	TArray<FString> Sounds = UBDSMNodes::GetSoundNames();
	for (const FBDSMSoundInfo& One : FBDSMAssetList::Get().Sounds) Sounds.Add(One.Path);
	return Sounds;
}

bool UBDSMMapLibrary::ListenToGameSound(const FString& Path)
{
	if (!Path.IsEmpty()) return BDSMGameSounds::Play(Path);
	BDSMGameSounds::Stop();
	return true;
}

ABDSMGameAsset* UBDSMMapLibrary::PlaceGameAsset(const FString& Path, const FTransform& Transform)
{
	UWorld* World = GetLevel();
	if (!World) return nullptr;
	FActorSpawnParameters Parameters;
	Parameters.ObjectFlags = RF_Transactional;
	ABDSMGameAsset* Asset = World->SpawnActor<ABDSMGameAsset>(ABDSMGameAsset::StaticClass(), Transform, Parameters);
	if (!Asset) return nullptr;
	Asset->SetActorLabel(FPaths::GetCleanFilename(Path));
	Asset->SetAsset(Path);
	return Asset;
}

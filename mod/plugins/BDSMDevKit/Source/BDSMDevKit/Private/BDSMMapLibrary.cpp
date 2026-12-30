#include "BDSMMapLibrary.h"

#include "BDSMActors.h"
#include "BDSMBlueprint.h"
#include "BDSMMap.h"
#include "BDSMProject.h"
#include "EdGraph/EdGraphNode.h"
#include "Editor.h"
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
static FString TranslateBlueprint(UWorld* World, TArray<FBDSMProblem>& Problems)
{
	ULevelScriptBlueprint* Blueprint = World->PersistentLevel->GetLevelScriptBlueprint(true);
	if (!Blueprint) return FString();
	// The values of the variables are those of the compiled Blueprint.
	if (!Blueprint->IsUpToDate()) FKismetEditorUtilities::CompileBlueprint(Blueprint, EBlueprintCompileOptions::SkipGarbageCollection);
	const FBDSMBlueprint Own(*Blueprint);
	for (const FBDSMNodeProblem& One : Own.Problems)
	{
		const FString Title = One.Node ? One.Node->GetNodeTitle(ENodeTitleType::ListView).ToString() : FString();
		Problems.Add({ true, FString::Printf(TEXT("Level Blueprint: '%s' %s"), *Title, *One.Text), nullptr });
	}
	if (Own.Problems.IsEmpty() && Blueprint->Status == BS_Error) Problems.Add({ true, TEXT("The Level Blueprint has errors. Compile it to see them"), nullptr });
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

static FString MakeScript(const ABDSMMapSettings& Settings, const TArray<FString>& Events)
{
	const FString Id = Quoted(Settings.Id);
	FString Text = FString::Printf(TEXT("local BDSM = require(\"BDSM\")\n\n")
		TEXT("local map = BDSM.add_map(%s, { id = %s, name = %s, base = %s, folder = \"map\" })\n"),
		*Id, *Id, *Quoted(Settings.Title), *Quoted(Settings.Base));
	for (const FString& Event : Events)
	{
		Text += FString::Printf(TEXT("\nmap:on_event(%s, function(event)\n    print(\"[%s] \" .. event.name .. \"\\n\")\nend)\n"), *Quoted(Event), *Settings.Id);
	}
	return Text;
}

bool UBDSMMapLibrary::ExportMap(const FString& ModFolder, TArray<FBDSMProblem>& Problems)
{
	Problems.Reset();
	auto Fail = [&Problems](const FString& Text) { Problems.Add({ true, Text, nullptr }); return false; };
	UWorld* World = GetLevel();
	if (!World) return Fail(TEXT("No level is open"));
	const FBDSMMap Map(World);
	Map.Check(Problems);
	const FString Script = TranslateBlueprint(World, Problems);
	if (HasErrors(Problems)) return false;
	const FString Folder = ModFolder.IsEmpty() ? GetDefaultModFolder() : FPaths::ConvertRelativePathToFull(ModFolder);
	if (Folder.IsEmpty()) return Fail(TEXT("This is not a project from BDSM. Make one on the DEVKIT page of the game"));

	IFileManager& Files = IFileManager::Get();
	if (!Files.MakeDirectory(*(Folder / TEXT("map")), true) || !Files.MakeDirectory(*(Folder / TEXT("Scripts")), true))
		return Fail(TEXT("The folder can't be made: ") + Folder);
	if (!Map.WriteModel(Folder / TEXT("map/map.glb"), Problems)) return HasErrors(Problems) ? false : Fail(TEXT("map.glb can't be written"));
	if (!Map.WriteJson(Folder / TEXT("map/map.json"))) return Fail(TEXT("map.json can't be written"));
	if (!Script.IsEmpty() && !FFileHelper::SaveStringToFile(Script, *(Folder / TEXT("Scripts/blueprint.lua")), FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM))
		return Fail(TEXT("blueprint.lua can't be written"));
	// These belong to the author from now on.
	auto AddNew = [&](const TCHAR* Name, const FString& Text)
	{
		return Files.FileExists(*(Folder / Name)) || FFileHelper::SaveStringToFile(Text, *(Folder / Name), FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM);
	};
	if (!AddNew(TEXT("mod.toml"), MakeManifest(*Map.Settings)) || !AddNew(TEXT("Scripts/main.lua"), MakeScript(*Map.Settings, Map.GetEvents())))
		return Fail(TEXT("The mod's files can't be written"));
	return !HasErrors(Problems);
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

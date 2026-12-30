#include "BDSMMapLibrary.h"

#include "BDSMActors.h"
#include "BDSMMap.h"
#include "Editor.h"
#include "HAL/FileManager.h"
#include "Misc/FileHelper.h"
#include "Misc/Paths.h"

static UWorld* GetLevel() { return GEditor ? GEditor->GetEditorWorldContext().World() : nullptr; }

static bool HasErrors(const TArray<FBDSMProblem>& Problems)
{
	return Problems.ContainsByPredicate([](const FBDSMProblem& One) { return One.bError; });
}

TArray<FBDSMProblem> UBDSMMapLibrary::CheckMap()
{
	TArray<FBDSMProblem> Problems;
	if (UWorld* World = GetLevel()) FBDSMMap(World).Check(Problems);
	return Problems;
}

FString UBDSMMapLibrary::GetDefaultModFolder()
{
	UWorld* World = GetLevel();
	const FString& Folder = GetDefault<UBDSMSettings>()->BDSMFolder.Path;
	const ABDSMMapSettings* Settings = World ? FBDSMMap(World).Settings : nullptr;
	return Folder.IsEmpty() || !Settings || Settings->Id.IsEmpty() ? FString() : Folder / TEXT("mods") / Settings->Id;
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
	if (HasErrors(Problems)) return false;
	const FString Folder = ModFolder.IsEmpty() ? GetDefaultModFolder() : FPaths::ConvertRelativePathToFull(ModFolder);
	if (Folder.IsEmpty()) return Fail(TEXT("Set the BDSM folder in the BDSM DevKit window first"));

	IFileManager& Files = IFileManager::Get();
	if (!Files.MakeDirectory(*(Folder / TEXT("map")), true) || !Files.MakeDirectory(*(Folder / TEXT("Scripts")), true))
		return Fail(TEXT("The folder can't be made: ") + Folder);
	if (!Map.WriteModel(Folder / TEXT("map/map.glb"), Problems)) return HasErrors(Problems) ? false : Fail(TEXT("map.glb can't be written"));
	if (!Map.WriteJson(Folder / TEXT("map/map.json"))) return Fail(TEXT("map.json can't be written"));
	// These belong to the author from now on.
	auto AddNew = [&](const TCHAR* Name, const FString& Text)
	{
		return Files.FileExists(*(Folder / Name)) || FFileHelper::SaveStringToFile(Text, *(Folder / Name), FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM);
	};
	if (!AddNew(TEXT("mod.toml"), MakeManifest(*Map.Settings)) || !AddNew(TEXT("Scripts/main.lua"), MakeScript(*Map.Settings, Map.GetEvents())))
		return Fail(TEXT("The mod's files can't be written"));
	return !HasErrors(Problems);
}

TArray<FBDSMGameMesh> UBDSMMapLibrary::FindGameMeshes(const FString& Words, int32 Limit)
{
	TArray<FString> Parts;
	Words.ParseIntoArrayWS(Parts);
	TArray<FBDSMGameMesh> Found;
	for (const TSharedPtr<FBDSMGameMesh>& Mesh : FBDSMAssetList::Get().Meshes)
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

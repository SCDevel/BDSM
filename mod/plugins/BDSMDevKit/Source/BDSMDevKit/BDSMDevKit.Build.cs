using UnrealBuildTool;

public class BDSMDevKit : ModuleRules
{
	public BDSMDevKit(ReadOnlyTargetRules Target) : base(Target)
	{
		PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
		// Each file is compiled alone, because names that only one file uses would meet otherwise.
		bUseUnity = false;
		PublicDependencyModuleNames.AddRange(new string[] { "Core", "CoreUObject", "Engine", "DeveloperSettings", "UnrealEd", "AssetDefinition" });
		PrivateDependencyModuleNames.AddRange(new string[] { "AssetRegistry", "MaterialEditor", "MeshDescription", "StaticMeshDescription", "GLTFExporter", "Json", "ImageWrapper", "ImageCore",
			"Landscape", "Slate", "SlateCore", "InputCore", "ToolMenus", "MessageLog", "Projects", "ContentBrowser", "Settings", "PlacementMode",
			"LevelSequence", "MovieScene", "MovieSceneTracks", "UniversalObjectLocator",
			"BDSMNodes", "BlueprintGraph", "Kismet", "KismetCompiler" });
	}
}

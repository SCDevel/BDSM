using UnrealBuildTool;

public class BDSMDevKit : ModuleRules
{
	public BDSMDevKit(ReadOnlyTargetRules Target) : base(Target)
	{
		PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
		PublicDependencyModuleNames.AddRange(new string[] { "Core", "CoreUObject", "Engine", "DeveloperSettings", "UnrealEd", "AssetDefinition" });
		PrivateDependencyModuleNames.AddRange(new string[] { "AssetRegistry", "MaterialEditor", "MeshDescription", "StaticMeshDescription", "GLTFExporter", "Json", "ImageWrapper", "ImageCore",
			"Landscape", "Slate", "SlateCore", "InputCore", "ToolMenus", "MessageLog", "ContentBrowser", "Settings" });
	}
}

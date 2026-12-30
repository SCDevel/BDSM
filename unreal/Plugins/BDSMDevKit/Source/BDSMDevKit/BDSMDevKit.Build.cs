using UnrealBuildTool;

public class BDSMDevKit : ModuleRules
{
	public BDSMDevKit(ReadOnlyTargetRules Target) : base(Target)
	{
		PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
		PublicDependencyModuleNames.AddRange(new string[] { "Core", "CoreUObject", "Engine", "DeveloperSettings" });
		PrivateDependencyModuleNames.AddRange(new string[] { "UnrealEd", "GLTFExporter", "Json", "ImageWrapper", "ImageCore",
			"Landscape", "Slate", "SlateCore", "InputCore", "ToolMenus", "WorkspaceMenuStructure", "MessageLog", "DesktopPlatform" });
	}
}

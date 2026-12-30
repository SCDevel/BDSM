using UnrealBuildTool;

// The nodes for Level Blueprints. Unreal doesn't let these use functions of a module that is only for the editor.
public class BDSMNodes : ModuleRules
{
	public BDSMNodes(ReadOnlyTargetRules Target) : base(Target)
	{
		PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
		PublicDependencyModuleNames.AddRange(new string[] { "Core", "CoreUObject", "Engine" });
	}
}

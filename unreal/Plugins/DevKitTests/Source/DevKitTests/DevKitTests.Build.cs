using UnrealBuildTool;

public class DevKitTests : ModuleRules
{
	public DevKitTests(ReadOnlyTargetRules Target) : base(Target)
	{
		PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
		PrivateDependencyModuleNames.AddRange(new string[] { "Core", "CoreUObject", "Engine", "UnrealEd", "BlueprintGraph", "Kismet", "BDSMDevKit", "BDSMNodes" });
	}
}

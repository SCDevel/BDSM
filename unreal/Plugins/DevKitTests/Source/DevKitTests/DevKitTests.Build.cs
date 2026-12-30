using UnrealBuildTool;

public class DevKitTests : ModuleRules
{
	public DevKitTests(ReadOnlyTargetRules Target) : base(Target)
	{
		PCHUsage = PCHUsageMode.UseExplicitOrSharedPCHs;
		// The table of functions, which only this module checks.
		PrivateIncludePaths.Add(System.IO.Path.Combine(Target.ProjectFile.Directory.ParentDirectory.FullName, "mod/plugins/BDSMDevKit/Source/BDSMDevKit/Private"));
		PrivateDependencyModuleNames.AddRange(new string[] { "Core", "CoreUObject", "Engine", "UnrealEd", "BlueprintGraph", "Kismet", "BDSMDevKit", "BDSMNodes", "LevelSequence", "MovieScene", "MovieSceneTracks" });
	}
}

#include "BDSMBlueprint.h"
#include "BDSMGameContent.h"
#include "BDSMMenu.h"
#include "BDSMProject.h"
#include "Misc/CoreDelegates.h"
#include "Modules/ModuleManager.h"

class FBDSMDevKitModule : public IModuleInterface
{
	virtual void StartupModule() override
	{
		FCoreDelegates::OnPostEngineInit.AddStatic(&FBDSMGameContent::Start);
		FCoreDelegates::OnPostEngineInit.AddStatic(&BDSMProject::Start);
		FCoreDelegates::OnPostEngineInit.AddStatic(&FBDSMBlueprint::CheckWhenCompiled);
		if (!IsRunningCommandlet()) BDSMMenu::Add();
	}

	virtual void ShutdownModule() override
	{
		BDSMProject::Stop();
		FBDSMGameContent::Stop();
		if (!IsRunningCommandlet()) BDSMMenu::Remove();
	}
};

IMPLEMENT_MODULE(FBDSMDevKitModule, BDSMDevKit)

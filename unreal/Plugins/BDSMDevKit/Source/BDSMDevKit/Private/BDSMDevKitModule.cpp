#include "BDSMGameContent.h"
#include "BDSMMenu.h"
#include "BDSMProjects.h"
#include "Misc/CoreDelegates.h"
#include "Modules/ModuleManager.h"

class FBDSMDevKitModule : public IModuleInterface
{
	virtual void StartupModule() override
	{
		FCoreDelegates::OnPostEngineInit.AddStatic(&FBDSMGameContent::Start);
		FCoreDelegates::OnPostEngineInit.AddStatic(&BDSMProjects::Start);
		if (!IsRunningCommandlet()) BDSMMenu::Add();
	}

	virtual void ShutdownModule() override
	{
		BDSMProjects::Stop();
		FBDSMGameContent::Stop();
		if (!IsRunningCommandlet()) BDSMMenu::Remove();
	}
};

IMPLEMENT_MODULE(FBDSMDevKitModule, BDSMDevKit)

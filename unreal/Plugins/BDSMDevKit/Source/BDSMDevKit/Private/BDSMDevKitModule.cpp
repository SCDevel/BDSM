#include "BDSMGameContent.h"
#include "BDSMMenu.h"
#include "Misc/CoreDelegates.h"
#include "Modules/ModuleManager.h"

class FBDSMDevKitModule : public IModuleInterface
{
	virtual void StartupModule() override
	{
		FCoreDelegates::OnPostEngineInit.AddStatic(&FBDSMGameContent::Start);
		if (!IsRunningCommandlet()) BDSMMenu::Add();
	}

	virtual void ShutdownModule() override
	{
		FBDSMGameContent::Stop();
		if (!IsRunningCommandlet()) BDSMMenu::Remove();
	}
};

IMPLEMENT_MODULE(FBDSMDevKitModule, BDSMDevKit)

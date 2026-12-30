#include "BDSMPanel.h"
#include "Framework/Docking/TabManager.h"
#include "MessageLogInitializationOptions.h"
#include "MessageLogModule.h"
#include "Modules/ModuleManager.h"
#include "Styling/AppStyle.h"
#include "ToolMenus.h"
#include "Widgets/Docking/SDockTab.h"
#include "WorkspaceMenuStructure.h"
#include "WorkspaceMenuStructureModule.h"

#define LOCTEXT_NAMESPACE "BDSMDevKit"

static const FName TabName(TEXT("BDSMDevKit"));

class FBDSMDevKitModule : public IModuleInterface
{
	virtual void StartupModule() override
	{
		if (IsRunningCommandlet()) return;
		FMessageLogInitializationOptions Options;
		Options.bShowPages = true;
		FModuleManager::LoadModuleChecked<FMessageLogModule>("MessageLog").RegisterLogListing(TabName, LOCTEXT("Log", "BDSM DevKit"), Options);
		FGlobalTabmanager::Get()->RegisterNomadTabSpawner(TabName, FOnSpawnTab::CreateLambda([](const FSpawnTabArgs&)
		{
			return SNew(SDockTab).TabRole(NomadTab) [ SNew(SBDSMPanel) ];
		}))
			.SetDisplayName(LOCTEXT("Title", "BDSM DevKit"))
			.SetTooltipText(LOCTEXT("Help", "Check and export maps for Bodycam, and place the game's meshes"))
			.SetGroup(WorkspaceMenu::GetMenuStructure().GetLevelEditorCategory())
			.SetIcon(FSlateIcon(FAppStyle::GetAppStyleSetName(), "LevelEditor.Tabs.Levels"));
		UToolMenus::RegisterStartupCallback(FSimpleMulticastDelegate::FDelegate::CreateRaw(this, &FBDSMDevKitModule::AddMenu));
	}

	virtual void ShutdownModule() override
	{
		if (IsRunningCommandlet()) return;
		UToolMenus::UnRegisterStartupCallback(this);
		UToolMenus::UnregisterOwner(this);
		if (FSlateApplication::IsInitialized()) FGlobalTabmanager::Get()->UnregisterNomadTabSpawner(TabName);
		if (FMessageLogModule* Log = FModuleManager::GetModulePtr<FMessageLogModule>("MessageLog")) Log->UnregisterLogListing(TabName);
	}

	void AddMenu()
	{
		FToolMenuOwnerScoped Owner(this);
		FToolMenuSection& Section = UToolMenus::Get()->ExtendMenu("LevelEditor.LevelEditorToolBar.User")->FindOrAddSection("BDSM");
		Section.AddEntry(FToolMenuEntry::InitToolBarButton("BDSMDevKit",
			FUIAction(FExecuteAction::CreateLambda([] { FGlobalTabmanager::Get()->TryInvokeTab(TabName); })),
			LOCTEXT("Button", "BDSM DevKit"), LOCTEXT("ButtonHelp", "Opens the BDSM DevKit window"),
			FSlateIcon(FAppStyle::GetAppStyleSetName(), "LevelEditor.Tabs.Levels")));
	}
};

IMPLEMENT_MODULE(FBDSMDevKitModule, BDSMDevKit)

#undef LOCTEXT_NAMESPACE

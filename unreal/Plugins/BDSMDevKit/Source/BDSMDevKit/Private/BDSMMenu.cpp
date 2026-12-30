#include "BDSMMenu.h"

#include "BDSMAssetList.h"
#include "BDSMGameContent.h"
#include "BDSMMapLibrary.h"
#include "ContentBrowserModule.h"
#include "Framework/Notifications/NotificationManager.h"
#include "IContentBrowserSingleton.h"
#include "ISettingsModule.h"
#include "Logging/MessageLog.h"
#include "Logging/TokenizedMessage.h"
#include "MessageLogInitializationOptions.h"
#include "MessageLogModule.h"
#include "Misc/UObjectToken.h"
#include "Modules/ModuleManager.h"
#include "Styling/AppStyle.h"
#include "ToolMenus.h"
#include "Widgets/Notifications/SNotificationList.h"

#define LOCTEXT_NAMESPACE "BDSMDevKit"

static const FName Name(TEXT("BDSMDevKit"));

void BDSMMenu::Notify(const FText& Text, bool bGood)
{
	FNotificationInfo Info(Text);
	Info.ExpireDuration = 6;
	if (const TSharedPtr<SNotificationItem> Item = FSlateNotificationManager::Get().AddNotification(Info))
		Item->SetCompletionState(bGood ? SNotificationItem::CS_Success : SNotificationItem::CS_Fail);
}

using BDSMMenu::Notify;

static void Report(const TArray<FBDSMProblem>& Problems, const FText& Summary, bool bGood)
{
	FMessageLog Log(Name);
	Log.NewPage(Summary);
	for (const FBDSMProblem& One : Problems)
	{
		const TSharedRef<FTokenizedMessage> Message = One.bError ? Log.Error() : Log.Warning();
		if (One.Actor) Message->AddToken(FUObjectToken::Create(One.Actor, FText::FromString(One.Actor->GetActorLabel())));
		Message->AddToken(FTextToken::Create(FText::FromString(One.Text)));
	}
	if (!Problems.IsEmpty()) Log.Open(EMessageSeverity::Info, true);
	Notify(Summary, bGood);
}

static void Check()
{
	const TArray<FBDSMProblem> Problems = UBDSMMapLibrary::CheckMap();
	const bool bGood = !Problems.ContainsByPredicate([](const FBDSMProblem& One) { return One.bError; });
	Report(Problems, Problems.IsEmpty() ? LOCTEXT("NoProblems", "No problems found")
		: FText::Format(LOCTEXT("Problems", "{0} {0}|plural(one=problem,other=problems) found"), Problems.Num()), bGood);
}

static void Export()
{
	TArray<FBDSMProblem> Problems;
	const bool bGood = UBDSMMapLibrary::ExportMap(FString(), Problems);
	Report(Problems, bGood ? FText::Format(LOCTEXT("Exported", "Exported to {0}"), FText::FromString(UBDSMMapLibrary::GetDefaultModFolder()))
		: LOCTEXT("NotExported", "The map was not exported"), bGood);
}

static void ShowAssets()
{
	if (FBDSMAssetList::GetFile().IsEmpty()) return Notify(LOCTEXT("NoFolder", "Set the BDSM folder in the BDSM DevKit settings first"), false);
	if (FBDSMAssetList::Get().IsEmpty()) return Notify(LOCTEXT("NoList", "There is no asset list yet. Open DEVKIT in Bodycam's BDSM menu to make it."), false);
	FBDSMGameContent::Refresh();
	FModuleManager::LoadModuleChecked<FContentBrowserModule>("ContentBrowser").Get().SyncBrowserToFolders({ TEXT("/Bodycam") });
}

static void ShowSettings()
{
	const UBDSMSettings* Settings = GetDefault<UBDSMSettings>();
	FModuleManager::LoadModuleChecked<ISettingsModule>("Settings").ShowViewer(Settings->GetContainerName(), Settings->GetCategoryName(), Settings->GetSectionName());
}

static void Fill(UToolMenu* Menu)
{
	auto Add = [Section = &Menu->AddSection("BDSM")](const TCHAR* Id, const FText& Label, const FText& Help, const TCHAR* Icon, void (*Run)())
	{
		Section->AddMenuEntry(Id, Label, Help, FSlateIcon(FAppStyle::GetAppStyleSetName(), Icon), FUIAction(FExecuteAction::CreateStatic(Run)));
	};
	Add(TEXT("Check"), LOCTEXT("Check", "Check Map"), LOCTEXT("CheckHelp", "Lists what would not work in the game"), TEXT("Icons.Check"), &Check);
	Add(TEXT("Export"), LOCTEXT("Export", "Export Map"), LOCTEXT("ExportHelp", "Checks the map and writes it to its project in the BDSM folder"), TEXT("Icons.Save"), &Export);
	Add(TEXT("Assets"), LOCTEXT("Assets", "Bodycam Assets"), LOCTEXT("AssetsHelp", "Shows the game's meshes and materials in the Content Browser"), TEXT("Icons.FolderOpen"), &ShowAssets);
	Add(TEXT("Settings"), LOCTEXT("Settings", "Settings"), LOCTEXT("SettingsHelp", "Opens the settings of BDSM DevKit"), TEXT("Icons.Settings"), &ShowSettings);
}

void BDSMMenu::Add()
{
	FMessageLogInitializationOptions Options;
	Options.bShowPages = true;
	FModuleManager::LoadModuleChecked<FMessageLogModule>("MessageLog").RegisterLogListing(Name, LOCTEXT("Log", "BDSM DevKit"), Options);
	UToolMenus::RegisterStartupCallback(FSimpleMulticastDelegate::FDelegate::CreateLambda([]
	{
		FToolMenuOwnerScoped Owner(Name);
		FToolMenuSection& Section = UToolMenus::Get()->ExtendMenu("LevelEditor.LevelEditorToolBar.User")->FindOrAddSection("BDSM");
		FToolMenuEntry Entry = FToolMenuEntry::InitComboButton("BDSM", FUIAction(), FNewToolMenuDelegate::CreateStatic(&Fill),
			LOCTEXT("Button", "BDSM"), LOCTEXT("ButtonHelp", "Check and export maps for Bodycam"), FSlateIcon(FAppStyle::GetAppStyleSetName(), "LevelEditor.Tabs.Levels"));
		Entry.StyleNameOverride = "CalloutToolbar"; // with its name
		Section.AddEntry(Entry);
	}));
}

void BDSMMenu::Remove()
{
	if (UObjectInitialized()) UToolMenus::UnregisterOwner(Name);
	if (FMessageLogModule* Log = FModuleManager::GetModulePtr<FMessageLogModule>("MessageLog")) Log->UnregisterLogListing(Name);
}

#undef LOCTEXT_NAMESPACE

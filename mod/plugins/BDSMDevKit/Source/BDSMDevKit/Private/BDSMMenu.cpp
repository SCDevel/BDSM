#include "BDSMMenu.h"

#include "ActorFactories/ActorFactoryClass.h"
#include "BDSMActors.h"
#include "BDSMAssetList.h"
#include "BDSMGameContent.h"
#include "BDSMLaunch.h"
#include "BDSMMapLibrary.h"
#include "BDSMProject.h"
#include "Containers/Ticker.h"
#include "ContentBrowserModule.h"
#include "EdGraph/EdGraphNode.h"
#include "Editor.h"
#include "Framework/Notifications/NotificationManager.h"
#include "IContentBrowserSingleton.h"
#include "IPlacementModeModule.h"
#include "ISettingsModule.h"
#include "Kismet2/KismetEditorUtilities.h"
#include "Logging/MessageLog.h"
#include "Logging/TokenizedMessage.h"
#include "MessageLogInitializationOptions.h"
#include "MessageLogModule.h"
#include "Misc/CoreDelegates.h"
#include "Misc/UObjectToken.h"
#include "Modules/ModuleManager.h"
#include "Styling/AppStyle.h"
#include "Styling/SlateIconFinder.h"
#include "ToolMenus.h"
#include "Widgets/Notifications/SNotificationList.h"

#define LOCTEXT_NAMESPACE "BDSMDevKit"

static const FName Name(TEXT("BDSMDevKit"));

/** Shows the actor or node that a problem is about. */
static void Show(TWeakObjectPtr<const UObject> Object)
{
	if (const AActor* Actor = Cast<AActor>(Object.Get()))
	{
		GEditor->SelectNone(false, true);
		GEditor->SelectActor(const_cast<AActor*>(Actor), true, true);
		GEditor->MoveViewportCamerasToActor(*const_cast<AActor*>(Actor), false);
	}
	else if (Object.IsValid()) FKismetEditorUtilities::BringKismetToFocusAttentionOnObject(Object.Get());
}

static void Notify(const FText& Text, bool bGood, const UObject* About = nullptr)
{
	FNotificationInfo Info(Text);
	Info.ExpireDuration = 6;
	if (About)
	{
		Info.Hyperlink = FSimpleDelegate::CreateStatic(&Show, TWeakObjectPtr<const UObject>(About));
		Info.HyperlinkText = LOCTEXT("ShowProblem", "Show the first problem");
	}
	if (const TSharedPtr<SNotificationItem> Item = FSlateNotificationManager::Get().AddNotification(Info))
		Item->SetCompletionState(bGood ? SNotificationItem::CS_Success : SNotificationItem::CS_Fail);
}

static void Report(const TArray<FBDSMProblem>& Problems, const FText& Summary, bool bGood)
{
	FMessageLog Log(Name);
	Log.NewPage(Summary);
	for (const FBDSMProblem& One : Problems)
	{
		const TSharedRef<FTokenizedMessage> Message = One.bError ? Log.Error() : Log.Warning();
		if (One.Actor) Message->AddToken(FUObjectToken::Create(One.Actor, FText::FromString(One.Actor->GetActorLabel())));
		Message->AddToken(FTextToken::Create(FText::FromString(One.Text)));
		if (One.Node) Message->AddToken(FActionToken::Create(LOCTEXT("ShowNode", "Show"), LOCTEXT("ShowNodeHelp", "Opens the Level Blueprint at this node"),
			FOnActionTokenExecuted::CreateStatic(&Show, TWeakObjectPtr<const UObject>(One.Node))));
	}
	// Errors come first, because they stop the export.
	const auto Find = [&Problems](bool bError) { return Problems.FindByPredicate([bError](const FBDSMProblem& One) { return One.bError == bError && (One.Actor || One.Node); }); };
	const FBDSMProblem* First = Find(true) ? Find(true) : Find(false);
	const UObject* About = !First ? nullptr : First->Actor ? static_cast<const UObject*>(First->Actor) : First->Node.Get();
	if (!Problems.IsEmpty()) Log.Open(EMessageSeverity::Info, true);
	Notify(Summary, bGood, About);
}

static void Check()
{
	const TArray<FBDSMProblem> Problems = UBDSMMapLibrary::CheckMap();
	const bool bGood = !Problems.ContainsByPredicate([](const FBDSMProblem& One) { return One.bError; });
	Report(Problems, Problems.IsEmpty() ? LOCTEXT("NoProblems", "No problems found")
		: FText::Format(LOCTEXT("Problems", "{0} {0}|plural(one=problem,other=problems) found"), Problems.Num()), bGood);
}

static bool ExportLevel()
{
	TArray<FBDSMProblem> Problems;
	const bool bGood = UBDSMMapLibrary::ExportMap(FString(), Problems);
	Report(Problems, bGood ? FText::Format(LOCTEXT("Exported", "Exported to {0}"), FText::FromString(UBDSMMapLibrary::GetDefaultModFolder()))
		: LOCTEXT("NotExported", "The map was not exported"), bGood);
	return bGood;
}

static void Export() { ExportLevel(); }

static void ExportAndInstall()
{
	if (!ExportLevel()) return;
	const FString Refused = BDSMProject::AskToInstall();
	if (!Refused.IsEmpty()) return Notify(FText::FromString(Refused), false);
	static FTSTicker::FDelegateHandle Waiting; // only one at a time
	FTSTicker::RemoveTicker(Waiting);
	Waiting = FTSTicker::GetCoreTicker().AddTicker(TEXT("BDSMInstall"), 0.5f, [Until = FPlatformTime::Seconds() + 15](float)
	{
		FString Problem;
		const BDSMProject::EInstall Result = BDSMProject::GetInstall(Problem);
		if (Result == BDSMProject::EInstall::Done) Notify(LOCTEXT("Installed", "Installed. Launch Map starts it. If Bodycam is open, restart it from the MODS page."), true);
		else if (Result == BDSMProject::EInstall::Failed) Notify(FText::Format(LOCTEXT("NotInstalled", "The mod was not installed: {0}"), FText::FromString(Problem)), false);
		else if (FPlatformTime::Seconds() < Until) return true;
		else Notify(LOCTEXT("InstallLater", "BDSM installs the map when it starts the next time."), true);
		return false;
	});
}

static void Launch()
{
	const bool bChanged = BDSMProject::HasChanged();
	const FText Problem = BDSMLaunch::Launch([](bool bStarted)
	{
		if (!bStarted) Notify(LOCTEXT("LaunchEnded", "Bodycam was not started. Update BDSM, or start it without Unreal to see why."), false);
	});
	if (!Problem.IsEmpty()) return Notify(Problem, false);
	Notify(bChanged ? LOCTEXT("LaunchOld", "Starting the installed version. The level has changed since: select Export And Install to update it.")
		: LOCTEXT("LaunchStarts", "Starting the map in Bodycam. The views of Unreal pause until it closes."), true);
	const double Free = BDSMLaunch::GetFreeGraphicsMemory();
	constexpr double Needed = 6; // what Bodycam used in tests, in GB
	if (Free >= 0 && Free < Needed) Notify(FText::Format(LOCTEXT("LaunchMemory", "Only {0} GB of graphics memory are free, and Bodycam uses about {1} GB. Close Unreal if the game stutters."),
		FText::AsNumber(Free, &FNumberFormattingOptions().SetMaximumFractionalDigits(1)), FText::AsNumber(Needed)), false);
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
	FToolMenuSection* Section = &Menu->AddSection("BDSM");
	auto Add = [Section](const TCHAR* Id, const FText& Label, const FText& Help, const TCHAR* Icon, void (*Run)())
	{
		Section->AddMenuEntry(Id, Label, Help, FSlateIcon(FAppStyle::GetAppStyleSetName(), Icon), FUIAction(FExecuteAction::CreateStatic(Run)));
	};
	Add(TEXT("Check"), LOCTEXT("Check", "Check Map"), LOCTEXT("CheckHelp", "Lists what would not work in the game"), TEXT("Icons.Check"), &Check);
	Add(TEXT("Export"), LOCTEXT("Export", "Export Map"), LOCTEXT("ExportHelp", "Checks the map and writes it to the folder map of this project"), TEXT("Icons.Save"), &Export);
	Add(TEXT("Install"), LOCTEXT("Install", "Export And Install"), LOCTEXT("InstallHelp", "Exports the map and updates the mod in your BDSM folder"), TEXT("Icons.Import"), &ExportAndInstall);
	Section->AddMenuEntry(TEXT("Launch"), LOCTEXT("Launch", "Launch Map"), TAttribute<FText>::CreateLambda([]
	{
		const FText Problem = BDSMLaunch::GetProblem();
		return Problem.IsEmpty() ? LOCTEXT("LaunchHelp", "Starts Bodycam and hosts the installed version of this map") : Problem;
	}), FSlateIcon(FAppStyle::GetAppStyleSetName(), "Icons.Toolbar.Play"), FUIAction(FExecuteAction::CreateStatic(&Launch), FCanExecuteAction::CreateLambda([] { return BDSMLaunch::GetProblem().IsEmpty(); })));
	Section->AddMenuEntry(TEXT("Collision"), LOCTEXT("Collision", "Show Collision"), LOCTEXT("CollisionHelp", "Shows where players are blocked, instead of the level's look"), FSlateIcon(FAppStyle::GetAppStyleSetName(), "Icons.Visible"),
		FUIAction(FExecuteAction::CreateLambda([] { UBDSMMapLibrary::ShowCollision(!UBDSMMapLibrary::IsCollisionShown()); }), FCanExecuteAction(), FIsActionChecked::CreateStatic(&UBDSMMapLibrary::IsCollisionShown)), EUserInterfaceActionType::ToggleButton);
	Add(TEXT("Assets"), LOCTEXT("Assets", "Bodycam Assets"), LOCTEXT("AssetsHelp", "Shows the game's meshes and materials in the Content Browser"), TEXT("Icons.FolderOpen"), &ShowAssets);
	Add(TEXT("Settings"), LOCTEXT("Settings", "Settings"), LOCTEXT("SettingsHelp", "Opens the settings of BDSM DevKit"), TEXT("Icons.Settings"), &ShowSettings);
}

/** What can be placed in a level, in the order of the menus. */
static TArray<UClass*> GetItems()
{
	return { ABDSMPlayerStart::StaticClass(), ABDSMZombieZone::StaticClass(), ABDSMZombieSpawn::StaticClass(), ABDSMTrigger::StaticClass(),
		ABDSMButton::StaticClass(), ABDSMText::StaticClass(), ABDSMMarker::StaticClass(), ABDSMDoor::StaticClass(), ABDSMWeaponBox::StaticClass(),
		ABDSMWalkable::StaticClass(), ABDSMGameAsset::StaticClass(), ABDSMCharacter::StaticClass(), ABDSMMapSettings::StaticClass() };
}

/** The right-click menu of the level: places an item where the player clicked. */
static void FillItems(UToolMenu* Menu)
{
	FToolMenuSection& Section = Menu->AddSection("BDSMItems");
	for (UClass* Class : GetItems())
	{
		Section.AddMenuEntry(Class->GetFName(), Class->GetDisplayNameText(), Class->GetToolTipText(), FSlateIconFinder::FindIconForClass(Class),
			FUIAction(FExecuteAction::CreateLambda([Class]
			{
				if (UActorFactory* Factory = GEditor->FindActorFactoryByClass(UActorFactoryClass::StaticClass())) GEditor->UseActorFactory(Factory, FAssetData(Class), nullptr);
			})));
	}
}

/** The category BDSM in Place Actors, and in the button Add of the toolbar. */
static void AddCategory()
{
	IPlacementModeModule& Placement = IPlacementModeModule::Get();
	Placement.RegisterPlacementCategory(FPlacementCategoryInfo(LOCTEXT("Category", "BDSM"), FSlateIcon(FAppStyle::GetAppStyleSetName(), "LevelEditor.Tabs.Levels"), Name, TEXT("BDSM"), 5, false));
	UActorFactory* Factory = GEditor->FindActorFactoryByClass(UActorFactoryClass::StaticClass());
	int32 Order = 0;
	for (UClass* Class : GetItems()) Placement.RegisterPlaceableItem(Name, MakeShared<FPlaceableItem>(Factory, FAssetData(Class), Order++));
}

void BDSMMenu::Add()
{
	FCoreDelegates::OnPostEngineInit.AddStatic(&AddCategory);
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

		FToolMenuEntry& Bar = UToolMenus::Get()->ExtendMenu("LevelEditor.MainMenu")->FindOrAddSection(NAME_None)
			.AddSubMenu("BDSM", LOCTEXT("Button", "BDSM"), LOCTEXT("ButtonHelp", "Check and export maps for Bodycam"), FNewToolMenuDelegate::CreateStatic(&Fill));
		Bar.InsertPosition = FToolMenuInsert("Help", EToolMenuInsertType::Before);

		for (const TCHAR* Menu : { TEXT("LevelEditor.ActorContextMenu"), TEXT("LevelEditor.EmptySelectionContextMenu") })
		{
			FToolMenuSection& Items = UToolMenus::Get()->ExtendMenu(Menu)->FindOrAddSection("BDSM", LOCTEXT("Items", "BDSM"), FToolMenuInsert(NAME_None, EToolMenuInsertType::First));
			Items.AddSubMenu("BDSMItems", LOCTEXT("AddItem", "Add BDSM Item"), LOCTEXT("AddItemHelp", "Places a BDSM item where you clicked"), FNewToolMenuDelegate::CreateStatic(&FillItems),
				false, FSlateIcon(FAppStyle::GetAppStyleSetName(), "Icons.Plus"));
		}
	}));
}

void BDSMMenu::Remove()
{
	if (IPlacementModeModule::IsAvailable()) IPlacementModeModule::Get().UnregisterPlacementCategory(Name);
	if (UObjectInitialized()) UToolMenus::UnregisterOwner(Name);
	if (FMessageLogModule* Log = FModuleManager::GetModulePtr<FMessageLogModule>("MessageLog")) Log->UnregisterLogListing(Name);
}

#undef LOCTEXT_NAMESPACE

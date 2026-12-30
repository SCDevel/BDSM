#include "BDSMPanel.h"

#include "BDSMActors.h"
#include "BDSMAssetList.h"
#include "BDSMMapLibrary.h"
#include "DesktopPlatformModule.h"
#include "Editor.h"
#include "Engine/Selection.h"
#include "Framework/Notifications/NotificationManager.h"
#include "IDesktopPlatform.h"
#include "LevelEditorViewport.h"
#include "Logging/MessageLog.h"
#include "Logging/TokenizedMessage.h"
#include "Misc/Paths.h"
#include "Misc/UObjectToken.h"
#include "ScopedTransaction.h"
#include "Widgets/Input/SButton.h"
#include "Widgets/Input/SSearchBox.h"
#include "Widgets/Layout/SBox.h"
#include "Widgets/Layout/SSeparator.h"
#include "Widgets/Notifications/SNotificationList.h"
#include "Widgets/SBoxPanel.h"
#include "Widgets/Text/STextBlock.h"

#define LOCTEXT_NAMESPACE "BDSMDevKit"

static constexpr int32 MostShown = 1000;

void SBDSMPanel::Construct(const FArguments& Args)
{
	auto Button = [this](const FText& Text, const FText& Help, FReply (SBDSMPanel::*Run)())
	{
		return SNew(SButton).Text(Text).ToolTipText(Help).HAlign(HAlign_Center).OnClicked(this, Run);
	};
	ChildSlot
	[
		SNew(SVerticalBox)
		+ SVerticalBox::Slot().AutoHeight().Padding(6)
		[
			SNew(SHorizontalBox)
			+ SHorizontalBox::Slot().FillWidth(1).Padding(2)
			[ Button(LOCTEXT("Check", "Check Map"), LOCTEXT("CheckHelp", "Lists what would not work in the game"), &SBDSMPanel::OnCheck) ]
			+ SHorizontalBox::Slot().FillWidth(1).Padding(2)
			[ Button(LOCTEXT("Export", "Export Map"), LOCTEXT("ExportHelp", "Checks the map and writes it to the BDSM mods folder"), &SBDSMPanel::OnExport) ]
		]
		+ SVerticalBox::Slot().AutoHeight().Padding(8, 0)
		[
			SNew(SHorizontalBox)
			+ SHorizontalBox::Slot().FillWidth(1).VAlign(VAlign_Center)
			[
				SNew(STextBlock).AutoWrapText(true).Text_Lambda([]
				{
					const FString& Folder = GetDefault<UBDSMSettings>()->BDSMFolder.Path;
					return Folder.IsEmpty() ? LOCTEXT("NoFolder", "BDSM folder: not set") : FText::Format(LOCTEXT("Folder", "BDSM folder: {0}"), FText::FromString(Folder));
				})
			]
			+ SHorizontalBox::Slot().AutoWidth()
			[ Button(LOCTEXT("Choose", "Choose..."), LOCTEXT("ChooseHelp", "The folder with BDSM.exe"), &SBDSMPanel::OnChooseFolder) ]
		]
		+ SVerticalBox::Slot().AutoHeight().Padding(6) [ SNew(SSeparator) ]
		+ SVerticalBox::Slot().AutoHeight().Padding(8, 0)
		[
			SNew(SSearchBox).HintText(LOCTEXT("Search", "Search the game's meshes")).OnTextChanged_Lambda([this](const FText& Text)
			{
				Search = Text.ToString();
				Refresh();
			})
		]
		+ SVerticalBox::Slot().AutoHeight().Padding(8, 4) [ SNew(STextBlock).AutoWrapText(true).Text(this, &SBDSMPanel::GetListText) ]
		+ SVerticalBox::Slot().FillHeight(1).Padding(6, 0)
		[
			SAssignNew(List, SListView<FItem>).ListItemsSource(&Shown).SelectionMode(ESelectionMode::Single)
				.OnGenerateRow(this, &SBDSMPanel::MakeRow).OnMouseButtonDoubleClick(this, &SBDSMPanel::Place)
		]
		+ SVerticalBox::Slot().AutoHeight().Padding(6)
		[
			SNew(SHorizontalBox)
			+ SHorizontalBox::Slot().FillWidth(1).Padding(2)
			[ Button(LOCTEXT("Place", "Place"), LOCTEXT("PlaceHelp", "Adds the mesh in front of the camera"), &SBDSMPanel::OnPlace) ]
			+ SHorizontalBox::Slot().FillWidth(1).Padding(2)
			[ Button(LOCTEXT("Use", "Use for Selected"), LOCTEXT("UseHelp", "Gives the selected game assets this mesh"), &SBDSMPanel::OnUse) ]
		]
	];
	Refresh();
}

void SBDSMPanel::Refresh()
{
	TArray<FString> Words;
	Search.ParseIntoArrayWS(Words);
	Shown.Reset();
	Matches = 0;
	for (const FItem& Mesh : FBDSMAssetList::Get().Meshes)
	{
		if (Words.ContainsByPredicate([&Mesh](const FString& Word) { return !Mesh->Path.Contains(Word); })) continue;
		if (++Matches <= MostShown) Shown.Add(Mesh);
	}
	List->RequestListRefresh();
}

FText SBDSMPanel::GetListText() const
{
	if (FBDSMAssetList::GetFile().IsEmpty()) return LOCTEXT("SetFolder", "Choose the BDSM folder to see the game's meshes.");
	if (FBDSMAssetList::Get().IsEmpty()) return LOCTEXT("NoList", "There is no asset list yet. Start Bodycam with BDSM, open the console in the lobby and enter: bdsm assets");
	return FText::Format(LOCTEXT("Count", "{0} {0}|plural(one=mesh,other=meshes)"), Matches);
}

TSharedRef<ITableRow> SBDSMPanel::MakeRow(FItem Item, const TSharedRef<STableViewBase>& Table)
{
	const FText Size = FText::FromString(FString::Printf(TEXT("%.0f x %.0f x %.0f cm%s"), Item->Size.X, Item->Size.Y, Item->Size.Z, Item->bSolid ? TEXT("") : TEXT(", not solid")));
	return SNew(STableRow<FItem>, Table).ToolTipText(FText::FromString(Item->Path)).Padding(2)
	[
		SNew(SHorizontalBox)
		+ SHorizontalBox::Slot().FillWidth(1) [ SNew(STextBlock).Text(FText::FromString(FPaths::GetCleanFilename(Item->Path))) ]
		+ SHorizontalBox::Slot().AutoWidth().Padding(8, 0) [ SNew(STextBlock).Text(Size).ColorAndOpacity(FSlateColor::UseSubduedForeground()) ]
	];
}

void SBDSMPanel::Place(FItem Item)
{
	if (!Item || !GEditor) return;
	const FScopedTransaction Transaction(LOCTEXT("PlaceAsset", "Place Game Asset"));
	FVector Where = FVector::ZeroVector;
	if (const FLevelEditorViewportClient* Client = GCurrentLevelEditingViewportClient)
		Where = Client->GetViewLocation() + Client->GetViewRotation().Vector() * (300 + Item->Size.GetMax());
	if (ABDSMGameAsset* Asset = UBDSMMapLibrary::PlaceGameAsset(Item->Path, FTransform(Where.GridSnap(10))))
	{
		GEditor->SelectNone(false, true);
		GEditor->SelectActor(Asset, true, true);
	}
}

FReply SBDSMPanel::OnPlace()
{
	const TArray<FItem> Selected = List->GetSelectedItems();
	if (!Selected.IsEmpty()) Place(Selected[0]);
	return FReply::Handled();
}

FReply SBDSMPanel::OnUse()
{
	const TArray<FItem> Selected = List->GetSelectedItems();
	if (Selected.IsEmpty() || !GEditor) return FReply::Handled();
	const FScopedTransaction Transaction(LOCTEXT("UseAsset", "Change Game Asset"));
	TArray<ABDSMGameAsset*> Assets;
	GEditor->GetSelectedActors()->GetSelectedObjects(Assets);
	for (ABDSMGameAsset* Asset : Assets) Asset->SetAsset(Selected[0]->Path);
	return FReply::Handled();
}

FReply SBDSMPanel::OnChooseFolder()
{
	UBDSMSettings* Settings = GetMutableDefault<UBDSMSettings>();
	FString Folder;
	if (FDesktopPlatformModule::Get()->OpenDirectoryDialog(FSlateApplication::Get().FindBestParentWindowHandleForDialogs(AsShared()),
		TEXT("The folder with BDSM.exe"), Settings->BDSMFolder.Path, Folder))
	{
		Settings->BDSMFolder.Path = Folder;
		Settings->SaveConfig();
		Refresh();
	}
	return FReply::Handled();
}

void SBDSMPanel::Report(const TArray<FBDSMProblem>& Problems, const FString& Summary, bool bGood)
{
	FMessageLog Log("BDSMDevKit");
	Log.NewPage(FText::FromString(Summary));
	for (const FBDSMProblem& One : Problems)
	{
		const TSharedRef<FTokenizedMessage> Message = One.bError ? Log.Error() : Log.Warning();
		if (One.Actor) Message->AddToken(FUObjectToken::Create(One.Actor, FText::FromString(One.Actor->GetActorLabel())));
		Message->AddToken(FTextToken::Create(FText::FromString(One.Text)));
	}
	if (!Problems.IsEmpty()) Log.Open(EMessageSeverity::Info, true);
	FNotificationInfo Info(FText::FromString(Summary));
	Info.ExpireDuration = 6;
	if (const TSharedPtr<SNotificationItem> Item = FSlateNotificationManager::Get().AddNotification(Info))
		Item->SetCompletionState(bGood ? SNotificationItem::CS_Success : SNotificationItem::CS_Fail);
}

FReply SBDSMPanel::OnCheck()
{
	const TArray<FBDSMProblem> Problems = UBDSMMapLibrary::CheckMap();
	const bool bGood = !Problems.ContainsByPredicate([](const FBDSMProblem& One) { return One.bError; });
	Report(Problems, Problems.IsEmpty() ? TEXT("No problems found") : FString::Printf(TEXT("%d problems found"), Problems.Num()), bGood);
	return FReply::Handled();
}

FReply SBDSMPanel::OnExport()
{
	TArray<FBDSMProblem> Problems;
	const bool bGood = UBDSMMapLibrary::ExportMap(FString(), Problems);
	Report(Problems, bGood ? TEXT("Exported to ") + UBDSMMapLibrary::GetDefaultModFolder() : FString(TEXT("The map was not exported")), bGood);
	return FReply::Handled();
}

#undef LOCTEXT_NAMESPACE

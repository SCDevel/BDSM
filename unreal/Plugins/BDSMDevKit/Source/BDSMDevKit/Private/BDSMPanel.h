#pragma once

#include "Widgets/SCompoundWidget.h"
#include "Widgets/Views/SListView.h"

struct FBDSMGameMesh;
struct FBDSMProblem;

/** The BDSM DevKit window: the BDSM folder, the game's assets, check and export. */
class SBDSMPanel : public SCompoundWidget
{
public:
	SLATE_BEGIN_ARGS(SBDSMPanel) {}
	SLATE_END_ARGS()

	void Construct(const FArguments& Args);

private:
	using FItem = TSharedPtr<FBDSMGameMesh>;

	void Refresh();
	FText GetListText() const;
	TSharedRef<ITableRow> MakeRow(FItem Item, const TSharedRef<STableViewBase>& Table);
	void Place(FItem Item);
	FReply OnPlace();
	FReply OnUse();
	FReply OnChooseFolder();
	FReply OnCheck();
	FReply OnExport();
	static void Report(const TArray<FBDSMProblem>& Problems, const FString& Summary, bool bGood);

	FString Search;
	TArray<FItem> Shown;
	int32 Matches = 0;
	TSharedPtr<SListView<FItem>> List;
};

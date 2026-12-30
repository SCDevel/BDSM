#include "BDSMBlueprint.h"

#include "BlueprintActionFilter.h"
#include "BlueprintBoundEventNodeSpawner.h"
#include "BlueprintFieldNodeSpawner.h"
#include "BlueprintGraphModule.h"
#include "BlueprintNodeSpawner.h"
#include "BlueprintVariableNodeSpawner.h"
#include "Engine/Blueprint.h"
#include "Engine/UserDefinedEnum.h"
#include "K2Node_ActorBoundEvent.h"
#include "K2Node_CallFunction.h"
#include "K2Node_CustomEvent.h"
#include "K2Node_MacroInstance.h"
#include "K2Node_SwitchEnum.h"
#include "K2Node_Variable.h"

namespace
{
	FDelegateHandle Handle;

	bool BelongsTo(const UBlueprint* Blueprint, const UClass* Owner) { return Owner && Owner->ClassGeneratedBy == Blueprint; }

	/** Unreal has hundreds of enums that no node here gives. One can only come from a variable or from the wire that is dragged. */
	bool HasEnum(const UBlueprint* Blueprint, const FBlueprintActionFilter& Filter, const UEnum* Enum)
	{
		return !Enum || Enum->IsA<UUserDefinedEnum>()
			|| Blueprint->NewVariables.ContainsByPredicate([&](const FBPVariableDescription& One) { return One.VarType.PinSubCategoryObject == Enum; })
			|| Filter.Context.Pins.ContainsByPredicate([&](const UEdGraphPin* Pin) { return Pin->PinType.PinSubCategoryObject == Enum; });
	}

	bool CanUse(const UBlueprint* Blueprint, const FBlueprintActionFilter& Filter, FBlueprintActionInfo& Action)
	{
		const UClass* Kind = Action.GetNodeClass();
		if (!Kind) return true;
		if (Kind->IsChildOf<UK2Node_Variable>())
		{
			const UBlueprintVariableNodeSpawner* Variable = Cast<UBlueprintVariableNodeSpawner>(Action.NodeSpawner);
			return Variable && (Variable->IsLocalVariable() || BelongsTo(Blueprint, Action.GetOwnerClass())) && FBDSMBlueprint::IsKnown(Variable->GetVarType());
		}
		if (Kind->IsChildOf<UK2Node_SwitchEnum>())
		{
			const UBlueprintFieldNodeSpawner* Switch = Cast<UBlueprintFieldNodeSpawner>(Action.NodeSpawner);
			return !Switch || HasEnum(Blueprint, Filter, Switch->GetField().Get<UEnum>());
		}
		if (Kind->IsChildOf<UK2Node_MacroInstance>())
		{
			// The user's own macros stay. A mistake in one is shown when the Blueprint is compiled.
			const UK2Node_MacroInstance* Macro = Cast<UK2Node_MacroInstance>(Action.NodeSpawner->GetTemplateNode());
			const UEdGraph* Graph = Macro ? Macro->GetMacroGraph() : nullptr;
			return Graph && (Graph->IsIn(Blueprint) || FBDSMBlueprint::CanHave(Graph));
		}
		if (Kind->IsChildOf<UK2Node_ActorBoundEvent>())
		{
			const UBlueprintBoundEventNodeSpawner* Event = Cast<UBlueprintBoundEventNodeSpawner>(Action.NodeSpawner);
			return Event && Event->GetEventDelegate() && FBDSMBlueprint::CanHaveEvent(Event->GetEventDelegate()->GetFName());
		}
		const UFunction* Function = Action.GetAssociatedFunction();
		if (Kind == UK2Node_CallFunction::StaticClass() && Function && BelongsTo(Blueprint, Function->GetOwnerClass())) return true;
		return FBDSMBlueprint::CanHave(Kind, Function);
	}

	bool IsHidden(const FBlueprintActionFilter& Filter, FBlueprintActionInfo& Action)
	{
		// Unreal asks for each of some ten thousand nodes, and a level can have thousands of actors.
		static TWeakObjectPtr<const UBlueprint> Last;
		static uint64 Frame = 0;
		static bool bForGame = false;
		for (const UBlueprint* Blueprint : Filter.Context.Blueprints)
		{
			if (Last != Blueprint || Frame != GFrameCounter)
			{
				Last = Blueprint;
				Frame = GFrameCounter;
				bForGame = FBDSMBlueprint::IsForGame(Blueprint);
			}
			if (bForGame && !CanUse(Blueprint, Filter, Action)) return true;
		}
		return false;
	}
}

void FBDSMBlueprint::StartMenu()
{
	auto& Filters = FModuleManager::LoadModuleChecked<FBlueprintGraphModule>(TEXT("BlueprintGraph")).GetExtendedActionMenuFilters();
	Handle = Filters.Add_GetRef(FBlueprintGraphModule::FActionMenuRejectionTest::CreateStatic(&IsHidden)).GetHandle();
}

void FBDSMBlueprint::StopMenu()
{
	FBlueprintGraphModule* Graph = FModuleManager::GetModulePtr<FBlueprintGraphModule>(TEXT("BlueprintGraph"));
	if (Graph) Graph->GetExtendedActionMenuFilters().RemoveAll([](const auto& One) { return One.GetHandle() == Handle; });
}

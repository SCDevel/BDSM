#include "MakeBlueprintsCommandlet.h"

#include "BDSMActors.h"
#include "BDSMNodes.h"
#include "EdGraphSchema_K2.h"
#include "Editor.h"
#include "Engine/Level.h"
#include "Engine/LevelScriptBlueprint.h"
#include "EngineUtils.h"
#include "FileHelpers.h"
#include "K2Node_ActorBoundEvent.h"
#include "K2Node_CallFunction.h"
#include "K2Node_IfThenElse.h"
#include "K2Node_Literal.h"
#include "K2Node_Timeline.h"
#include "K2Node_VariableGet.h"
#include "K2Node_VariableSet.h"
#include "Kismet/KismetStringLibrary.h"
#include "Kismet/KismetSystemLibrary.h"
#include "Kismet2/BlueprintEditorUtils.h"
#include "Kismet2/CompilerResultsLog.h"
#include "Kismet2/KismetEditorUtilities.h"
#include "Modules/ModuleManager.h"

IMPLEMENT_MODULE(FDefaultModuleImpl, DevKitTests)

DEFINE_LOG_CATEGORY_STATIC(LogTests, Log, All);

namespace
{
	/** Puts nodes into a Level Blueprint. */
	struct FMaker
	{
		UWorld* World;
		ULevelScriptBlueprint* Blueprint;
		UEdGraph* Graph;

		template <typename T> T* Add(TFunctionRef<void(T&)> SetUp = [](T&) {})
		{
			T* Node = NewObject<T>(Graph);
			SetUp(*Node);
			Graph->AddNode(Node);
			Node->CreateNewGuid();
			Node->PostPlacedNewNode();
			Node->AllocateDefaultPins();
			return Node;
		}

		UK2Node_CallFunction* Call(UClass* Class, const TCHAR* Name, const TMap<FString, FString>& Values = {})
		{
			UK2Node_CallFunction* Node = Add<UK2Node_CallFunction>([&](UK2Node_CallFunction& One) { One.FunctionReference.SetExternalMember(Name, Class); });
			for (const auto& Value : Values) Node->FindPinChecked(FName(*Value.Key))->DefaultValue = Value.Value;
			return Node;
		}

		UK2Node_VariableGet* Get(FName Name) { return Add<UK2Node_VariableGet>([&](UK2Node_VariableGet& One) { One.VariableReference.SetSelfMember(Name); }); }

		UK2Node_VariableSet* Set(FName Name, const TCHAR* Value = TEXT(""))
		{
			UK2Node_VariableSet* Node = Add<UK2Node_VariableSet>([&](UK2Node_VariableSet& One) { One.VariableReference.SetSelfMember(Name); });
			Node->FindPinChecked(Name, EGPD_Input)->DefaultValue = Value;
			return Node;
		}

		UK2Node_Literal* Actor(const TCHAR* Label) { return Add<UK2Node_Literal>([&](UK2Node_Literal& One) { One.SetObjectRef(Find(Label)); }); }

		UEdGraphNode* On(const TCHAR* Label, FName Event)
		{
			AActor* Owner = Find(Label);
			const FMulticastDelegateProperty* Property = FindFProperty<FMulticastDelegateProperty>(Owner->GetClass(), Event);
			return Add<UK2Node_ActorBoundEvent>([&](UK2Node_ActorBoundEvent& One) { One.InitializeActorBoundEventParams(Owner, Property); });
		}

		AActor* Find(const TCHAR* Label) const
		{
			for (TActorIterator<AActor> Actor(World); Actor; ++Actor) if (Actor->GetActorLabel() == Label) return *Actor;
			UE_LOG(LogTests, Fatal, TEXT("There is no actor %s"), Label);
			return nullptr;
		}

		void Link(UEdGraphPin* From, UEdGraphPin* To)
		{
			if (!GetDefault<UEdGraphSchema_K2>()->TryCreateConnection(From, To)) UE_LOG(LogTests, Error, TEXT("%s can't be connected to %s"), *From->GetName(), *To->GetName());
		}

		void Link(UEdGraphNode* From, FName Pin, UEdGraphNode* To) { Link(From->FindPinChecked(Pin, EGPD_Output), To->FindPinChecked(UEdGraphSchema_K2::PN_Execute)); }

		/** Connects the nodes with white wires, one after the other. */
		void Chain(TArray<UEdGraphNode*> Nodes)
		{
			for (int32 Index = 1; Index < Nodes.Num(); ++Index) Link(Nodes[Index - 1], UEdGraphSchema_K2::PN_Then, Nodes[Index]);
		}
	};

	UK2Node_CallFunction* Print(FMaker& Make, const TCHAR* Text) { return Make.Call(UKismetSystemLibrary::StaticClass(), TEXT("PrintString"), { { TEXT("InString"), Text } }); }

	// On Used > Print > Branch: the first time Delay > Open Gate > Show Message, later only Print.
	void Trial(FMaker& Make)
	{
		ABDSMButton* Button = CastChecked<ABDSMButton>(Make.Find(TEXT("open_east")));
		Button->OpensGate.Empty();
		Button->bOnce = false;
		FEdGraphPinType Boolean;
		Boolean.PinCategory = UEdGraphSchema_K2::PC_Boolean;
		FBlueprintEditorUtils::AddMemberVariable(Make.Blueprint, TEXT("Locked"), Boolean, TEXT("true"));

		UK2Node_IfThenElse* Branch = Make.Add<UK2Node_IfThenElse>();
		UEdGraphNode* Open = Make.Call(UBDSMNodes::StaticClass(), TEXT("OpenGate"));
		Make.Chain({ Make.On(TEXT("open_east"), TEXT("OnUsed")), Print(Make, TEXT("used")), Branch });
		Make.Link(Make.Get(TEXT("Locked"))->GetValuePin(), Branch->GetConditionPin());
		Make.Link(Make.Actor(TEXT("east"))->GetValuePin(), Open->FindPinChecked(FName(TEXT("Gate"))));
		UEdGraphNode* Set = Make.Set(TEXT("Locked"), TEXT("false"));
		Make.Link(Branch, UEdGraphSchema_K2::PN_Then, Set);
		Make.Chain({ Set, Make.Call(UKismetSystemLibrary::StaticClass(), TEXT("Delay"), { { TEXT("Duration"), TEXT("2.0") } }), Print(Make, TEXT("after the delay")), Open,
			Make.Call(UBDSMNodes::StaticClass(), TEXT("ShowMessage"), { { TEXT("Text"), TEXT("The gate is open.") } }), Print(Make, TEXT("done")) });
		Make.Link(Branch, UEdGraphSchema_K2::PN_Else, Print(Make, TEXT("already open")));
	}

	// What can't work: a function that isn't known, and a gate that is none.
	void Mistakes(FMaker& Make)
	{
		UEdGraphNode* Open = Make.Call(UBDSMNodes::StaticClass(), TEXT("OpenGate"));
		Make.Link(Make.Actor(TEXT("Floor"))->GetValuePin(), Open->FindPinChecked(FName(TEXT("Gate"))));
		Make.Chain({ Make.On(TEXT("crossed"), TEXT("OnEntered")), Open, Make.Call(UKismetSystemLibrary::StaticClass(), TEXT("QuitGame")), Make.Call(UBDSMNodes::StaticClass(), TEXT("CloseGate")) });
	}
}

int32 UMakeBlueprintsCommandlet::Main(const FString& Params)
{
	const TPair<const TCHAR*, void (*)(FMaker&)> Levels[] = { { TEXT("Trial"), &Trial }, { TEXT("Mistakes"), &Mistakes } };
	for (const auto& Level : Levels)
	{
		UWorld* World = UEditorLoadingAndSavingUtils::LoadMap(TEXT("/Game/Example/Example"));
		if (!World) return 1;
		ULevelScriptBlueprint* Blueprint = World->PersistentLevel->GetLevelScriptBlueprint();
		FMaker Make{ World, Blueprint, FBlueprintEditorUtils::FindEventGraph(Blueprint) };
		CastChecked<ABDSMMapSettings>(Make.Find(TEXT("Settings")))->Id = FString(TEXT("blueprint-")) + FString(Level.Key).ToLower();
		Level.Value(Make);
		FCompilerResultsLog Results;
		FKismetEditorUtilities::CompileBlueprint(Blueprint, EBlueprintCompileOptions::SkipGarbageCollection, &Results);
		for (const auto& Message : Results.Messages) UE_LOG(LogTests, Display, TEXT("%s: %s"), Level.Key, *Message->ToText().ToString());
		const FString Path = FString(TEXT("/Game/Tests/")) + Level.Key;
		UE_LOG(LogTests, Display, TEXT("%s: %d errors, %d warnings, saved: %d"), Level.Key, Results.NumErrors, Results.NumWarnings, UEditorLoadingAndSavingUtils::SaveMap(World, Path));
	}
	GLog->Flush();
	FPlatformMisc::RequestExitWithStatus(true, 0);
	return 0;
}

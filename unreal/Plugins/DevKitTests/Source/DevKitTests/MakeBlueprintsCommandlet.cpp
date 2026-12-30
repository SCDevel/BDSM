#include "MakeBlueprintsCommandlet.h"

#include "BDSMActors.h"
#include "BDSMBlueprint.h"
#include "BDSMBlueprintFunctions.h"
#include "BDSMNodes.h"
#include "EdGraphSchema_K2.h"
#include "Editor.h"
#include "Engine/Level.h"
#include "Engine/LevelScriptBlueprint.h"
#include "EngineUtils.h"
#include "FileHelpers.h"
#include "K2Node_ActorBoundEvent.h"
#include "K2Node_CallFunction.h"
#include "K2Node_CallArrayFunction.h"
#include "K2Node_CommutativeAssociativeBinaryOperator.h"
#include "K2Node_Composite.h"
#include "K2Node_CustomEvent.h"
#include "K2Node_EnumEquality.h"
#include "K2Node_EnumInequality.h"
#include "K2Node_Event.h"
#include "K2Node_ExecutionSequence.h"
#include "K2Node_FormatText.h"
#include "K2Node_FunctionEntry.h"
#include "K2Node_FunctionResult.h"
#include "K2Node_GetArrayItem.h"
#include "K2Node_IfThenElse.h"
#include "K2Node_Knot.h"
#include "K2Node_MacroInstance.h"
#include "K2Node_MakeArray.h"
#include "K2Node_MultiGate.h"
#include "K2Node_Select.h"
#include "K2Node_SwitchEnum.h"
#include "K2Node_SwitchInteger.h"
#include "K2Node_SwitchString.h"
#include "Kismet/KismetArrayLibrary.h"
#include "Kismet/KismetMathLibrary.h"
#include "Kismet/KismetTextLibrary.h"
#include "K2Node_Literal.h"
#include "Channels/MovieSceneChannelProxy.h"
#include "Channels/MovieSceneDoubleChannel.h"
#include "EdGraphNode_Comment.h"
#include "LevelSequence.h"
#include "LevelSequenceActor.h"
#include "MovieScene.h"
#include "Sections/MovieScene3DTransformSection.h"
#include "Tracks/MovieScene3DTransformTrack.h"
#include "K2Node_Timeline.h"
#include "K2Node_VariableGet.h"
#include "K2Node_VariableSet.h"
#include "Kismet/KismetStringLibrary.h"
#include "Kismet/KismetSystemLibrary.h"
#include "Kismet2/BlueprintEditorUtils.h"
#include "Kismet2/CompilerResultsLog.h"
#include "Kismet2/KismetEditorUtilities.h"
#include "Misc/FileHelper.h"
#include "Misc/Paths.h"
#include "Modules/ModuleManager.h"

IMPLEMENT_MODULE(FDefaultModuleImpl, DevKitTests)

DEFINE_LOG_CATEGORY_STATIC(LogTests, Log, All);

namespace
{
	UEdGraphPin* Need(const UEdGraphNode* Node, FName Name, EEdGraphPinDirection Side = EGPD_MAX)
	{
		if (UEdGraphPin* Pin = Node->FindPin(Name, Side)) return Pin;
		// Unreal writes some of its names with spaces and some without.
		const auto Short = [](FName One) { return One.ToString().Replace(TEXT(" "), TEXT("")); };
		for (UEdGraphPin* Pin : Node->Pins) if (Short(Pin->PinName) == Short(Name) && (Side == EGPD_MAX || Pin->Direction == Side)) return Pin;
		FString Names;
		for (const UEdGraphPin* Pin : Node->Pins) Names += TEXT(" '") + Pin->PinName.ToString() + TEXT("'");
		UE_LOG(LogTests, Fatal, TEXT("%s has no pin %s, but%s"), *Node->GetNodeTitle(ENodeTitleType::ListView).ToString(), *Name.ToString(), *Names);
		return nullptr;
	}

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
			for (const auto& Value : Values) Need(Node, FName(*Value.Key))->DefaultValue = Value.Value;
			return Node;
		}

		UK2Node_VariableGet* Get(FName Name) { return Add<UK2Node_VariableGet>([&](UK2Node_VariableGet& One) { One.VariableReference.SetSelfMember(Name); }); }

		UK2Node_VariableSet* Set(FName Name, const TCHAR* Value = TEXT(""))
		{
			UK2Node_VariableSet* Node = Add<UK2Node_VariableSet>([&](UK2Node_VariableSet& One) { One.VariableReference.SetSelfMember(Name); });
			Need(Node, Name, EGPD_Input)->DefaultValue = Value;
			return Node;
		}

		UK2Node_Literal* Actor(const TCHAR* Label) { return Add<UK2Node_Literal>([&](UK2Node_Literal& One) { One.SetObjectRef(Find(Label)); }); }

		UEdGraphNode* On(const TCHAR* Label, FName Event)
		{
			AActor* Owner = Find(Label);
			const FMulticastDelegateProperty* Property = FindFProperty<FMulticastDelegateProperty>(Owner->GetClass(), Event);
			return Add<UK2Node_ActorBoundEvent>([&](UK2Node_ActorBoundEvent& One) { One.InitializeActorBoundEventParams(Owner, Property); });
		}

		/** The node of a function or event of this Blueprint. */
		UK2Node_CallFunction* Own(const TCHAR* Name, const TMap<FString, FString>& Values = {})
		{
			UK2Node_CallFunction* Node = Add<UK2Node_CallFunction>([&](UK2Node_CallFunction& One) { One.FunctionReference.SetSelfMember(Name); });
			for (const auto& Value : Values) Need(Node, FName(*Value.Key))->DefaultValue = Value.Value;
			return Node;
		}

		/** One of Unreal's own macros. */
		UEdGraphNode* Macro(const TCHAR* Name)
		{
			const UBlueprint* Macros = LoadObject<UBlueprint>(nullptr, TEXT("/Engine/EditorBlueprintResources/StandardMacros.StandardMacros"));
			for (UEdGraph* One : Macros->MacroGraphs) if (One->GetName() == Name) return Add<UK2Node_MacroInstance>([&](UK2Node_MacroInstance& Node) { Node.SetMacroGraph(One); });
			UE_LOG(LogTests, Fatal, TEXT("There is no macro %s"), Name);
			return nullptr;
		}

		UEdGraphNode* Begin()
		{
			return Add<UK2Node_Event>([](UK2Node_Event& One)
			{
				One.EventReference.SetExternalMember(TEXT("ReceiveBeginPlay"), AActor::StaticClass());
				One.bOverrideFunction = true;
			});
		}

		AActor* Find(const TCHAR* Label) const
		{
			for (TActorIterator<AActor> Actor(World); Actor; ++Actor) if (Actor->GetActorLabel().Equals(Label, ESearchCase::CaseSensitive)) return *Actor;
			UE_LOG(LogTests, Fatal, TEXT("There is no actor %s"), Label);
			return nullptr;
		}

		void Link(UEdGraphPin* From, UEdGraphPin* To)
		{
			if (!GetDefault<UEdGraphSchema_K2>()->TryCreateConnection(From, To)) UE_LOG(LogTests, Error, TEXT("%s can't be connected to %s"), *From->GetName(), *To->GetName());
		}

		void Link(UEdGraphNode* From, FName Pin, UEdGraphNode* To) { Link(Need(From, Pin, EGPD_Output), Need(To, UEdGraphSchema_K2::PN_Execute)); }

		/** Connects the nodes with white wires, one after the other. */
		void Chain(TArray<UEdGraphNode*> Nodes)
		{
			for (int32 Index = 1; Index < Nodes.Num(); ++Index) Link(Nodes[Index - 1], UEdGraphSchema_K2::PN_Then, Nodes[Index]);
		}
	};

	FEdGraphPinType Type(FName Kind, EPinContainerType Container = EPinContainerType::None)
	{
		FEdGraphPinType One;
		One.PinCategory = Kind;
		One.ContainerType = Container;
		if (Kind == UEdGraphSchema_K2::PC_Real) One.PinSubCategory = UEdGraphSchema_K2::PC_Double;
		if (Kind == UEdGraphSchema_K2::PC_Struct) One.PinSubCategoryObject = TBaseStructure<FVector>::Get();
		return One;
	}

	/** Follows a graph along its white wires, and writes into the variable Out what happens. */
	struct FStory
	{
		FMaker& Make;
		UEdGraphPin* Last = nullptr; // the white wire to go on from

		FStory& On(UEdGraphPin* Pin) { Last = Pin; return *this; }
		FStory& After(UEdGraphNode* Node, const TCHAR* Pin) { return On(Need(Node, FName(Pin), EGPD_Output)); }

		FStory& Do(UEdGraphNode* Node, const TCHAR* Enter = TEXT("execute"))
		{
			// Some macros have a start without a name.
			UEdGraphPin* First = Node->FindPin(FName(Enter), EGPD_Input);
			for (UEdGraphPin* Pin : Node->Pins) if (!First && Pin->Direction == EGPD_Input && Pin->PinType.PinCategory == UEdGraphSchema_K2::PC_Exec) First = Pin;
			Make.Link(Last, First);
			Last = Node->FindPin(UEdGraphSchema_K2::PN_Then, EGPD_Output);
			return *this;
		}

		FStory& Say(const TCHAR* Text, UEdGraphPin* Value = nullptr)
		{
			UEdGraphNode* Join = Make.Add<UK2Node_CommutativeAssociativeBinaryOperator>([](UK2Node_CommutativeAssociativeBinaryOperator& One)
			{
				One.SetFromFunction(UKismetStringLibrary::StaticClass()->FindFunctionByName(TEXT("Concat_StrStr")));
				One.NumAdditionalInputs = 1;
			});
			Make.Link(Make.Get(TEXT("Out"))->GetValuePin(), Need(Join, FName(TEXT("A"))));
			Need(Join, FName(TEXT("B")))->DefaultValue = FString(Text) + TEXT(" ");
			// Unreal itself adds the node that makes a text of another type.
			if (Value) Make.Link(Value, Need(Join, FName(TEXT("C"))));
			UEdGraphNode* Set = Make.Set(TEXT("Out"));
			Make.Link(Need(Join, UEdGraphSchema_K2::PN_ReturnValue), Need(Set, FName(TEXT("Out")), EGPD_Input));
			return Do(Set);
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
		Make.Link(Make.Actor(TEXT("east"))->GetValuePin(), Need(Open, FName(TEXT("Gate"))));
		UEdGraphNode* Set = Make.Set(TEXT("Locked"), TEXT("false"));
		Make.Link(Branch, UEdGraphSchema_K2::PN_Then, Set);
		Make.Chain({ Set, Make.Call(UKismetSystemLibrary::StaticClass(), TEXT("Delay"), { { TEXT("Duration"), TEXT("2.0") } }), Print(Make, TEXT("after the delay")), Open,
			Make.Call(UBDSMNodes::StaticClass(), TEXT("ShowMessage"), { { TEXT("Text"), TEXT("The gate is open.") } }), Print(Make, TEXT("done")) });
		Make.Link(Branch, UEdGraphSchema_K2::PN_Else, Print(Make, TEXT("already open")));
	}

	// The example in the template of a map.
	void Template(FMaker& Make)
	{
		UEdGraphNode* Open = Make.Call(UBDSMNodes::StaticClass(), TEXT("OpenGate"));
		UK2Node_Literal* Gate = Make.Actor(TEXT("east"));
		Make.Link(Gate->GetValuePin(), Need(Open, FName(TEXT("Gate"))));
		const TArray<UEdGraphNode*> Nodes = { Make.On(TEXT("open_east"), TEXT("OnUsed")), Make.Call(UKismetSystemLibrary::StaticClass(), TEXT("Delay"), { { TEXT("Duration"), TEXT("2.0") } }), Open,
			Make.Call(UBDSMNodes::StaticClass(), TEXT("ShowMessage"), { { TEXT("Text"), TEXT("The gate is open.") } }) };
		Make.Chain(Nodes);
		for (int32 Index = 0; Index < Nodes.Num(); ++Index) Nodes[Index]->NodePosX = Index * 320;
		Gate->NodePosX = 320;
		Gate->NodePosY = 160;
		UEdGraphNode_Comment* Note = Make.Add<UEdGraphNode_Comment>();
		Note->NodePosX = -48;
		Note->NodePosY = -96;
		Note->NodeWidth = 1330;
		Note->NodeHeight = 360;
		Note->NodeComment = TEXT("An example: the button opens the gate after two seconds. Right-click for more nodes, in the category BDSM.");
	}

	// The example in the template of a map for zombies.
	void Zombies(FMaker& Make)
	{
		UClass* Own = UBDSMNodes::StaticClass();
		int32 Row = 0;
		// A row of nodes with a comment around it. An actor is below the node that uses it.
		const auto Show = [&](const TArray<TPair<UEdGraphNode*, const TCHAR*>>& Nodes, const TCHAR* Text)
		{
			for (int32 Index = 0; Index < Nodes.Num(); ++Index)
			{
				UEdGraphNode* Node = Nodes[Index].Key;
				Node->NodePosX = Index * 340;
				Node->NodePosY = Row;
				if (Index) Make.Link(Nodes[Index - 1].Key, UEdGraphSchema_K2::PN_Then, Node);
				if (!Nodes[Index].Value) continue;
				UK2Node_Literal* Actor = Make.Actor(Nodes[Index].Value);
				UEdGraphPin** Pin = Node->Pins.FindByPredicate([](const UEdGraphPin* One) { return One->Direction == EGPD_Input && One->PinType.PinCategory == UEdGraphSchema_K2::PC_Object && !One->bHidden; });
				Make.Link(Actor->GetValuePin(), *Pin);
				Actor->NodePosX = Node->NodePosX - 40;
				Actor->NodePosY = Row + 280;
			}
			UEdGraphNode_Comment* Note = Make.Add<UEdGraphNode_Comment>();
			Note->NodePosX = -60;
			Note->NodePosY = Row - 100;
			Note->NodeWidth = Nodes.Num() * 340 + 60;
			Note->NodeHeight = 460;
			Note->NodeComment = Text;
			Row += 560;
		};
		Show({ { Make.Begin(), nullptr }, { Make.Call(Own, TEXT("SwitchZoneOff")), TEXT("storage") }, { Make.Call(Own, TEXT("TurnLightOff")), TEXT("Storage_Lamp") } },
			TEXT("At the start, no zombies appear in the storage room, and it is dark."));
		Show({ { Make.On(TEXT("open_storage"), TEXT("OnUsed")), nullptr },
				{ Make.Call(Own, TEXT("MoveObject"), { { TEXT("Offset"), TEXT("290, 0, 0") }, { TEXT("Seconds"), TEXT("2.0") } }), TEXT("storage_door") },
				{ Make.Call(Own, TEXT("TurnLightOn")), TEXT("Storage_Lamp") }, { Make.Call(Own, TEXT("SwitchZoneOn")), TEXT("storage") },
				{ Make.Call(Own, TEXT("ShowMessage"), { { TEXT("Text"), TEXT("The storage room is open.") } }), nullptr } },
			TEXT("The button slides the door into the wall. Completed runs when the door is open: then the light goes on, and zombies can appear in the room."));
	}

	/** Every function that the translator knows, with several inputs each. */
	void Functions(FMaker& Make)
	{
		const TArray<UClass*> Libraries = { UKismetMathLibrary::StaticClass(), UKismetStringLibrary::StaticClass(), UKismetTextLibrary::StaticClass(), UKismetArrayLibrary::StaticClass(), UKismetSystemLibrary::StaticClass() };
		const TMap<FName, TArray<TArray<FString>>> Values = {
			{ UEdGraphSchema_K2::PC_Boolean, { { TEXT("true"), TEXT("false") }, { TEXT("true"), TEXT("true") }, { TEXT("false"), TEXT("false") }, { TEXT("false"), TEXT("true") } } },
			{ UEdGraphSchema_K2::PC_Int, { { TEXT("7"), TEXT("3"), TEXT("10") }, { TEXT("-17"), TEXT("5"), TEXT("9") }, { TEXT("0"), TEXT("0"), TEXT("0") }, { TEXT("2147483647"), TEXT("2"), TEXT("4") } } },
			{ UEdGraphSchema_K2::PC_Int64, { { TEXT("7"), TEXT("3"), TEXT("10") }, { TEXT("-17"), TEXT("5"), TEXT("9") }, { TEXT("0"), TEXT("0"), TEXT("0") }, { TEXT("5000000000"), TEXT("2"), TEXT("4") } } },
			{ UEdGraphSchema_K2::PC_Byte, { { TEXT("7"), TEXT("3") }, { TEXT("200"), TEXT("100") }, { TEXT("0"), TEXT("0") }, { TEXT("255"), TEXT("2") } } },
			{ UEdGraphSchema_K2::PC_Real, { { TEXT("2.5"), TEXT("1.25"), TEXT("4.0"), TEXT("1.0"), TEXT("9.0") }, { TEXT("-7.75"), TEXT("2.0"), TEXT("3.5"), TEXT("0.5"), TEXT("-1.0") }, { TEXT("0.0"), TEXT("0.0"), TEXT("0.0"), TEXT("0.0"), TEXT("0.0") }, { TEXT("0.3"), TEXT("-0.4"), TEXT("0.7"), TEXT("5.0"), TEXT("6.0") } } },
			{ UEdGraphSchema_K2::PC_String, { { TEXT("Hello World, hello"), TEXT("hello"), TEXT("Bye") }, { TEXT("  a,b,,C "), TEXT(","), TEXT("") }, { TEXT(""), TEXT(""), TEXT("") }, { TEXT("-12.5 h\u00e9llo"), TEXT("\u00e9"), TEXT("e") } } },
			{ UEdGraphSchema_K2::PC_Name, { { TEXT("Abc"), TEXT("aBC") }, { TEXT("One"), TEXT("Two") }, { TEXT("None"), TEXT("None") }, { TEXT("x"), TEXT("None") } } },
			{ UEdGraphSchema_K2::PC_Text, { { TEXT("Hello"), TEXT("hello") }, { TEXT("  a b "), TEXT("c") }, { TEXT(""), TEXT("") }, { TEXT("Same"), TEXT("Same") } } },
			{ UEdGraphSchema_K2::PC_Struct, { { TEXT("1.0,2.0,3.0"), TEXT("4.0,-5.0,6.5") }, { TEXT("-0.5,100.25,0.0"), TEXT("2.0,0.0,1.0") }, { TEXT("0.0,0.0,0.0"), TEXT("0.0,0.0,0.0") }, { TEXT("3.0,4.0,0.0"), TEXT("3.0,4.0,0.0") } } },
		};
		const TSet<FName> Others = { TEXT("Delay"), TEXT("PrintString"), TEXT("PrintText"), TEXT("PrintWarning"), TEXT("LogString"), TEXT("K2_IsValidTimerHandle"), TEXT("K2_InvalidateTimerHandle") };
		UEdGraphPin* Last = Need(Make.Begin(), UEdGraphSchema_K2::PN_Then);
		TArray<FName> Names;
		GetBDSMFunctions().GetKeys(Names);
		Names.Sort(FNameLexicalLess());
		int32 Count = 0, Skipped = 0;
		for (const FName Name : Names)
		{
			UFunction* Function = nullptr;
			for (UClass* Library : Libraries) if (UFunction* One = Library->FindFunctionByName(Name)) Function = One;
			if (!Function)
			{
				UE_LOG(LogTests, Error, TEXT("Unreal has no function %s"), *Name.ToString());
				continue;
			}
			// The inputs that the text names must exist.
			FString Text = GetBDSMFunctions()[Name];
			for (int32 From; Text.FindChar('{', From); Text.RightChopInline(From + 1))
			{
				int32 To;
				if (Text.RightChop(From).FindChar('}', To) && To > 1 && FChar::IsAlpha(Text[From + 1]) && !Function->FindPropertyByName(FName(*Text.Mid(From + 1, To - 1))))
				{
					UE_LOG(LogTests, Error, TEXT("%s has no input for %s"), *Name.ToString(), *Text.Mid(From, To + 1));
				}
			}
			// Lists are in Flow, and chance can't be compared.
			if (Function->GetOwnerClass() == UKismetArrayLibrary::StaticClass() || Name.ToString().StartsWith(TEXT("Random")) || Name.ToString().Contains(TEXT("Timer")) || Others.Contains(Name))
			{
				++Skipped;
				continue;
			}
			for (int32 Round = 0; Round < 4; ++Round)
			{
				UK2Node_CallFunction* Node = Make.Call(Function->GetOwnerClass(), *Name.ToString());
				if (Node->Pins.ContainsByPredicate([](const UEdGraphPin* Pin) { return Pin->Direction == EGPD_Input && Pin->PinType.IsArray(); }))
				{
					Make.Graph->RemoveNode(Node);
					++Skipped;
					break;
				}
				int32 Input = 0;
				for (UEdGraphPin* Pin : Node->Pins)
				{
					const TArray<TArray<FString>>* Known = Values.Find(Pin->PinType.PinCategory);
					if (Pin->Direction != EGPD_Input || !Known || (Pin->PinType.PinSubCategoryObject.Get() && Pin->PinType.PinCategory == UEdGraphSchema_K2::PC_Byte)) continue;
					const TArray<FString>& Row = (*Known)[Round];
					const FString& Value = Row[Input++ % Row.Num()];
					if (Pin->PinType.PinCategory == UEdGraphSchema_K2::PC_Text)
					{
						// These inputs need a wire.
						UEdGraphNode* Literal = Make.Call(UKismetSystemLibrary::StaticClass(), TEXT("MakeLiteralText"));
						Need(Literal, FName(TEXT("Value")))->DefaultTextValue = FText::AsCultureInvariant(Value);
						Make.Link(Need(Literal, UEdGraphSchema_K2::PN_ReturnValue), Pin);
					}
					else if (Pin->PinType.bIsReference && Pin->PinType.PinCategory == UEdGraphSchema_K2::PC_Struct)
					{
						TArray<FString> Parts;
						Value.ParseIntoArray(Parts, TEXT(","));
						check(Parts.Num() == 3);
						UEdGraphNode* Place = Make.Call(UKismetMathLibrary::StaticClass(), TEXT("MakeVector"), { { TEXT("X"), *Parts[0] }, { TEXT("Y"), *Parts[1] }, { TEXT("Z"), *Parts[2] } });
						Make.Link(Need(Place, UEdGraphSchema_K2::PN_ReturnValue), Pin);
					}
					else Pin->DefaultValue = Value;
				}
				for (UEdGraphPin* Pin : TArray<UEdGraphPin*>(Node->Pins))
				{
					if (Pin->Direction != EGPD_Output) continue;
					const FName Variable(*FString::Printf(TEXT("%s %d %s"), *Name.ToString(), Round + 1, *Pin->PinName.ToString()));
					FEdGraphPinType Kind = Pin->PinType;
					Kind.bIsReference = Kind.bIsConst = false;
					FBlueprintEditorUtils::AddMemberVariable(Make.Blueprint, Variable, Kind);
					UEdGraphNode* Set = Make.Set(Variable);
					Make.Link(Pin, Need(Set, Variable, EGPD_Input));
					Make.Link(Last, Need(Set, UEdGraphSchema_K2::PN_Execute));
					Last = Need(Set, UEdGraphSchema_K2::PN_Then);
					++Count;
				}
			}
		}
		UE_LOG(LogTests, Display, TEXT("%d values of %d functions, %d not compared"), Count, Names.Num(), Skipped);
	}

	/** Loops, switches, own functions, lists and the rest that isn't a single function. */
	void Flow(FMaker& Make)
	{
		using FSchema = UEdGraphSchema_K2;
		UClass* const Lists = UKismetArrayLibrary::StaticClass();
		UClass* const Maths = UKismetMathLibrary::StaticClass();
		const auto Variable = [&](const TCHAR* Name, const FEdGraphPinType& Kind, const TCHAR* Value = TEXT("")) { FBlueprintEditorUtils::AddMemberVariable(Make.Blueprint, Name, Kind, Value); };
		Variable(TEXT("Out"), Type(FSchema::PC_String));
		Variable(TEXT("Count"), Type(FSchema::PC_Int), TEXT("2"));
		Variable(TEXT("Numbers"), Type(FSchema::PC_Int, EPinContainerType::Array), TEXT("(5,3,9)"));
		Variable(TEXT("Copy"), Type(FSchema::PC_Int, EPinContainerType::Array));
		Variable(TEXT("Words"), Type(FSchema::PC_String, EPinContainerType::Array), TEXT("(\"one\",\"Two\")"));
		Variable(TEXT("Place"), Type(FSchema::PC_Struct), TEXT("1.0,2.0,3.0"));
		Variable(TEXT("Price"), Type(FSchema::PC_Real), TEXT("1234.5678"));

		// Own function: Twice(Value, Label) returns the double and a text, and leaves early for 0.
		UEdGraph* Graph = FBlueprintEditorUtils::CreateNewGraph(Make.Blueprint, TEXT("Twice"), UEdGraph::StaticClass(), UEdGraphSchema_K2::StaticClass());
		FBlueprintEditorUtils::AddFunctionGraph<UClass>(Make.Blueprint, Graph, true, nullptr);
		{
			FMaker Inner{ Make.World, Make.Blueprint, Graph };
			TArray<UK2Node_FunctionEntry*> Entries;
			Graph->GetNodesOfClass(Entries);
			UK2Node_FunctionEntry* Entry = Entries[0];
			Entry->CreateUserDefinedPin(TEXT("Value"), Type(FSchema::PC_Int), EGPD_Output);
			Entry->CreateUserDefinedPin(TEXT("Label"), Type(FSchema::PC_String), EGPD_Output);
			FBlueprintEditorUtils::AddLocalVariable(Make.Blueprint, Graph, TEXT("Sum"), Type(FSchema::PC_Int), TEXT("1"));
			UK2Node_FunctionResult* Result = FBlueprintEditorUtils::FindOrCreateFunctionResultNode(Entry);
			Result->CreateUserDefinedPin(TEXT("Double"), Type(FSchema::PC_Int), EGPD_Input);
			Result->CreateUserDefinedPin(TEXT("Text"), Type(FSchema::PC_String), EGPD_Input);
			UK2Node_FunctionResult* Early = Inner.Add<UK2Node_FunctionResult>([&](UK2Node_FunctionResult& One) { One.FunctionReference = Result->FunctionReference; });
			Early->ReconstructNode();
			if (UEdGraphPin* Pin = Early->FindPin(FName(TEXT("Text")))) Pin->DefaultValue = TEXT("nothing");
			// Sequence: first maybe leave, then add the value twice in a loop, then return.
			UEdGraphNode* Parts = Inner.Add<UK2Node_ExecutionSequence>();
			UK2Node_IfThenElse* Branch = Inner.Add<UK2Node_IfThenElse>();
			UEdGraphNode* Zero = Inner.Call(Maths, TEXT("EqualEqual_IntInt"), { { TEXT("B"), TEXT("0") } });
			for (UEdGraphPin* Pin : TArray<UEdGraphPin*>(Entry->Pins)) if (Pin->PinType.PinCategory == FSchema::PC_Exec) { Pin->BreakAllPinLinks(); Inner.Link(Pin, Need(Parts, FSchema::PN_Execute)); }
			Inner.Link(Need(Entry, FName(TEXT("Value"))), Need(Zero, FName(TEXT("A"))));
			Inner.Link(Need(Zero, FSchema::PN_ReturnValue), Branch->GetConditionPin());
			Inner.Link(Parts, TEXT("then_0"), Branch);
			Inner.Link(Branch->GetThenPin(), Early->GetExecPin());
			UEdGraphNode* Loop = Inner.Macro(TEXT("ForLoop"));
			Need(Loop, FName(TEXT("FirstIndex")))->DefaultValue = TEXT("1");
			Need(Loop, FName(TEXT("LastIndex")))->DefaultValue = TEXT("2");
			Inner.Link(Parts, TEXT("then_1"), Loop);
			const FGuid Id = FBlueprintEditorUtils::FindLocalVariableGuidByName(Make.Blueprint, Graph, TEXT("Sum"));
			const auto Local = [&](UK2Node_Variable& One) { One.VariableReference.SetLocalMember(TEXT("Sum"), Graph->GetName(), Id); };
			UK2Node_VariableSet* Set = Inner.Add<UK2Node_VariableSet>(Local);
			UEdGraphNode* Sum = Inner.Call(Maths, TEXT("Add_IntInt"));
			Inner.Link(Inner.Add<UK2Node_VariableGet>(Local)->GetValuePin(), Need(Sum, FName(TEXT("A"))));
			Inner.Link(Need(Entry, FName(TEXT("Value"))), Need(Sum, FName(TEXT("B"))));
			Inner.Link(Need(Sum, FSchema::PN_ReturnValue), Need(Set, FName(TEXT("Sum")), EGPD_Input));
			Inner.Link(Loop, TEXT("LoopBody"), Set);
			Result->GetExecPin()->BreakAllPinLinks();
			Inner.Link(Need(Loop, FName(TEXT("Completed"))), Result->GetExecPin());
			Inner.Link(Inner.Add<UK2Node_VariableGet>(Local)->GetValuePin(), Need(Result, FName(TEXT("Double"))));
			Inner.Link(Need(Entry, FName(TEXT("Label"))), Need(Result, FName(TEXT("Text"))));
		}
		// Own event with an input.
		UK2Node_CustomEvent* Event = Make.Add<UK2Node_CustomEvent>([](UK2Node_CustomEvent& One) { One.CustomFunctionName = TEXT("Tell"); });
		Event->CreateUserDefinedPin(TEXT("What"), Type(FSchema::PC_String), EGPD_Output);
		FStory Told{ Make };
		Told.After(Event, TEXT("then")).Say(TEXT("told"), Need(Event, FName(TEXT("What"))));
		FKismetEditorUtilities::GenerateBlueprintSkeleton(Make.Blueprint, true);

		UEdGraphNode* Parts = Make.Add<UK2Node_ExecutionSequence>();
		for (int32 Index = 0; Index < 45; ++Index) CastChecked<UK2Node_ExecutionSequence>(Parts)->AddInputPin();
		Make.Link(Make.Begin(), FSchema::PN_Then, Parts);
		int32 Part = 0;
		FStory Story{ Make };
		const auto Next = [&]() -> FStory& { return Story.On(Need(Parts, FName(*FString::Printf(TEXT("then_%d"), Part++)))); };
		const auto Pin = [](UEdGraphNode* Node, const TCHAR* Name) { return Need(Node, FName(Name)); };
		const auto Loop = [&](const TCHAR* Name) { UEdGraphNode* Node = Make.Macro(Name); Pin(Node, TEXT("FirstIndex"))->DefaultValue = TEXT("1"); Pin(Node, TEXT("LastIndex"))->DefaultValue = TEXT("4"); return Node; };

		UEdGraphNode* For = Loop(TEXT("ForLoop"));
		Next().Do(For);
		Story.After(For, TEXT("LoopBody")).Say(TEXT("for"), Pin(For, TEXT("Index")));
		Story.After(For, TEXT("Completed")).Say(TEXT("for-end"), Pin(For, TEXT("Index")));

		UEdGraphNode* Break = Loop(TEXT("ForLoopWithBreak"));
		UK2Node_IfThenElse* Two = Make.Add<UK2Node_IfThenElse>();
		UEdGraphNode* Same = Make.Call(Maths, TEXT("EqualEqual_IntInt"), { { TEXT("B"), TEXT("2") } });
		Make.Link(Pin(Break, TEXT("Index")), Pin(Same, TEXT("A")));
		Make.Link(Pin(Same, TEXT("ReturnValue")), Two->GetConditionPin());
		Next().Do(Break);
		Story.After(Break, TEXT("LoopBody")).Say(TEXT("break"), Pin(Break, TEXT("Index"))).Do(Two);
		Make.Link(Two->GetThenPin(), Pin(Break, TEXT("Break")));
		Story.After(Break, TEXT("Completed")).Say(TEXT("break-end"));

		// While Count < 1000: Count = Count * 3, through a bend in the wire.
		UEdGraphNode* While = Make.Macro(TEXT("WhileLoop"));
		UEdGraphNode* Small = Make.Call(Maths, TEXT("Less_IntInt"), { { TEXT("B"), TEXT("1000") } });
		UEdGraphNode* Triple = Make.Call(Maths, TEXT("Multiply_IntInt"), { { TEXT("B"), TEXT("3") } });
		UK2Node_Knot* Knot = Make.Add<UK2Node_Knot>();
		Make.Link(Make.Get(TEXT("Count"))->GetValuePin(), Knot->GetInputPin());
		Make.Link(Knot->GetOutputPin(), Pin(Small, TEXT("A")));
		Make.Link(Knot->GetOutputPin(), Pin(Triple, TEXT("A")));
		Make.Link(Pin(Small, TEXT("ReturnValue")), Pin(While, TEXT("Condition")));
		UEdGraphNode* SetCount = Make.Set(TEXT("Count"));
		Make.Link(Pin(Triple, TEXT("ReturnValue")), Need(SetCount, FName(TEXT("Count")), EGPD_Input));
		Next().Do(While);
		Story.After(While, TEXT("LoopBody")).Do(SetCount).Say(TEXT("while"), Need(SetCount, FName(TEXT("Output_Get")), EGPD_Output));
		Story.After(While, TEXT("Completed")).Say(TEXT("while-end"));

		// Do Once, Do N, Flip Flop and Gate, each used several times by a loop.
		const auto Often = [&](const TCHAR* Name) { UEdGraphNode* Node = Loop(TEXT("ForLoop")); Next().Do(Node); return Story.After(Node, TEXT("LoopBody")), Node; };
		Often(TEXT("DoOnce"));
		UEdGraphNode* Once = Make.Macro(TEXT("DoOnce"));
		Story.Do(Once, TEXT("execute")).After(Once, TEXT("Completed")).Say(TEXT("once"));
		Often(TEXT("DoN"));
		UEdGraphNode* DoN = Make.Macro(TEXT("Do N"));
		Pin(DoN, TEXT("N"))->DefaultValue = TEXT("3");
		Story.Do(DoN, TEXT("Enter")).After(DoN, TEXT("Exit")).Say(TEXT("n"), Pin(DoN, TEXT("Counter")));
		Often(TEXT("FlipFlop"));
		UEdGraphNode* Flip = Make.Macro(TEXT("FlipFlop"));
		Story.Do(Flip).After(Flip, TEXT("A")).Say(TEXT("flip"), Pin(Flip, TEXT("IsA")));
		Story.After(Flip, TEXT("B")).Say(TEXT("flop"), Pin(Flip, TEXT("IsA")));
		UEdGraphNode* Door = Make.Macro(TEXT("Gate"));
		Pin(Door, TEXT("bStartClosed"))->DefaultValue = TEXT("true");
		Story.After(Door, TEXT("Exit")).Say(TEXT("gate"));
		Next().Do(Door, TEXT("Enter"));
		Next().Do(Door, TEXT("Open"));
		Next().Do(Door, TEXT("Enter"));
		Next().Do(Door, TEXT("Toggle"));
		Next().Do(Door, TEXT("Enter"));

		// Lists: changing a copy must not change the original.
		const auto List = [&](const TCHAR* Name, const TCHAR* Of, const TMap<FString, FString>& Values = {})
		{
			UK2Node_CallFunction* Node = Make.Add<UK2Node_CallArrayFunction>([&](UK2Node_CallArrayFunction& One) { One.SetFromFunction(UKismetArrayLibrary::StaticClass()->FindFunctionByName(Name)); });
			UEdGraphPin* Target = Node->FindPin(FName(TEXT("TargetArray")));
			Make.Link(Make.Get(Of)->GetValuePin(), Target ? Target : Pin(Node, TEXT("ArrayA")));
			for (const auto& Value : Values) Pin(Node, *Value.Key)->DefaultValue = Value.Value;
			return Node;
		};
		UEdGraphNode* SetCopy = Make.Set(TEXT("Copy"));
		Make.Link(Make.Get(TEXT("Numbers"))->GetValuePin(), Need(SetCopy, FName(TEXT("Copy")), EGPD_Input));
		Next().Do(SetCopy);
		UEdGraphNode* Added = List(TEXT("Array_Add"), TEXT("Copy"), { { TEXT("NewItem"), TEXT("9") } });
		Story.Do(Added).Say(TEXT("added-at"), Pin(Added, TEXT("ReturnValue")));
		UEdGraphNode* Unique = List(TEXT("Array_AddUnique"), TEXT("Copy"), { { TEXT("NewItem"), TEXT("3") } });
		Story.Do(Unique).Say(TEXT("unique-at"), Pin(Unique, TEXT("ReturnValue")));
		Story.Do(List(TEXT("Array_Insert"), TEXT("Copy"), { { TEXT("NewItem"), TEXT("-4") }, { TEXT("Index"), TEXT("1") } }));
		UEdGraphNode* Gone = List(TEXT("Array_RemoveItem"), TEXT("Copy"), { { TEXT("Item"), TEXT("9") } });
		Story.Do(Gone).Say(TEXT("removed"), Pin(Gone, TEXT("ReturnValue")));
		Story.Do(List(TEXT("Array_Remove"), TEXT("Copy"), { { TEXT("IndexToRemove"), TEXT("0") } }));
		Story.Do(List(TEXT("Array_Remove"), TEXT("Copy"), { { TEXT("IndexToRemove"), TEXT("17") } }));
		Story.Do(List(TEXT("Array_Set"), TEXT("Copy"), { { TEXT("Index"), TEXT("4") }, { TEXT("Item"), TEXT("8") }, { TEXT("bSizeToFit"), TEXT("true") } }));
		Story.Do(List(TEXT("Array_Swap"), TEXT("Copy"), { { TEXT("FirstIndex"), TEXT("0") }, { TEXT("SecondIndex"), TEXT("4") } }));
		Story.Do(List(TEXT("Array_Reverse"), TEXT("Copy")));
		UEdGraphNode* Append = List(TEXT("Array_Append"), TEXT("Copy"));
		Make.Link(Make.Get(TEXT("Numbers"))->GetValuePin(), Pin(Append, TEXT("SourceArray")));
		Story.Do(Append);
		UEdGraphNode* Sort = Make.Call(Lists, TEXT("SortIntArray"));
		Make.Link(Make.Get(TEXT("Copy"))->GetValuePin(), Pin(Sort, TEXT("TargetArray")));
		Next().Do(Sort);
		UEdGraphNode* SortWords = Make.Call(Lists, TEXT("SortStringArray"), { { TEXT("SortOrder"), TEXT("Descending") } });
		Make.Link(Make.Get(TEXT("Words"))->GetValuePin(), Pin(SortWords, TEXT("TargetArray")));
		Story.Do(SortWords);
		for (const TCHAR* Name : { TEXT("ForEachLoop"), TEXT("ReverseForEachLoop"), TEXT("ForEachLoopWithBreak") })
		{
			UEdGraphNode* Each = Make.Macro(Name);
			Make.Link(Make.Get(TEXT("Copy"))->GetValuePin(), Pin(Each, TEXT("Array")));
			Next().Do(Each, Each->FindPin(FName(TEXT("Exec"))) ? TEXT("Exec") : TEXT("execute"));
			Story.After(Each, TEXT("LoopBody")).Say(TEXT("each"), Pin(Each, TEXT("Array Element")));
		}
		Next();
		for (const TCHAR* Name : { TEXT("Array_Length"), TEXT("Array_LastIndex"), TEXT("Array_IsEmpty"), TEXT("Array_IsNotEmpty") }) Story.Say(Name, Pin(List(Name, TEXT("Numbers")), TEXT("ReturnValue")));
		Story.Say(TEXT("find"), Pin(List(TEXT("Array_Find"), TEXT("Numbers"), { { TEXT("ItemToFind"), TEXT("9") } }), TEXT("ReturnValue")));
		Story.Say(TEXT("contains"), Pin(List(TEXT("Array_Contains"), TEXT("Words"), { { TEXT("ItemToFind"), TEXT("TWO") } }), TEXT("ReturnValue")));
		Story.Say(TEXT("valid"), Pin(List(TEXT("Array_IsValidIndex"), TEXT("Numbers"), { { TEXT("IndexToTest"), TEXT("3") } }), TEXT("ReturnValue")));
		for (const TCHAR* Index : { TEXT("1"), TEXT("12") })
		{
			UK2Node_GetArrayItem* Item = Make.Add<UK2Node_GetArrayItem>();
			Make.Link(Make.Get(TEXT("Numbers"))->GetValuePin(), Item->GetTargetArrayPin());
			Item->GetIndexPin()->DefaultValue = Index;
			Story.Say(TEXT("item"), Item->GetResultPin());
		}
		UK2Node_MakeArray* Array = Make.Add<UK2Node_MakeArray>([](UK2Node_MakeArray& One) { One.NumInputs = 3; });
		UEdGraphNode* Words = Make.Call(UKismetStringLibrary::StaticClass(), TEXT("JoinStringArray"), { { TEXT("Separator"), TEXT("+") } });
		Make.Link(Array->GetOutputPin(), Pin(Words, TEXT("SourceArray")));
		for (const TCHAR* Index : { TEXT("[0]"), TEXT("[2]") }) Pin(Array, Index)->DefaultValue = Index;
		Story.Say(TEXT("joined"), Pin(Words, TEXT("ReturnValue")));
		for (const TCHAR* Name : { TEXT("MaxOfIntArray"), TEXT("MinOfIntArray") })
		{
			UEdGraphNode* Best = Make.Call(Maths, Name);
			Make.Link(Make.Get(TEXT("Numbers"))->GetValuePin(), Pin(Best, TEXT("IntArray")));
			for (UEdGraphPin* One : TArray<UEdGraphPin*>(Best->Pins)) if (One->Direction == EGPD_Output) Story.Say(TEXT("best"), One);
		}

		// Switches, each in a loop from 1 to 4.
		UEdGraphNode* Around = Loop(TEXT("ForLoop"));
		UK2Node_SwitchInteger* Number = Make.Add<UK2Node_SwitchInteger>([](UK2Node_SwitchInteger& One) { One.StartIndex = 2; });
		Number->AddPinToSwitchNode();
		Number->AddPinToSwitchNode();
		Make.Link(Pin(Around, TEXT("Index")), Number->GetSelectionPin());
		Next().Do(Around).After(Around, TEXT("LoopBody")).Do(Number);
		Story.After(Number, TEXT("2")).Say(TEXT("two"));
		Story.After(Number, TEXT("3")).Say(TEXT("three"));
		Story.On(Number->GetDefaultPin()).Say(TEXT("other"));
		for (const bool bExact : { true, false })
		{
			UK2Node_SwitchString* Word = Make.Add<UK2Node_SwitchString>([&](UK2Node_SwitchString& One) { One.PinNames = { TEXT("abc"), TEXT("ABC d") }; One.bIsCaseSensitive = bExact; });
			// Sets the comparison, as the Details panel does.
			FPropertyChangedEvent Changed(UK2Node_SwitchString::StaticClass()->FindPropertyByName(TEXT("bIsCaseSensitive")));
			Word->PostEditChangeProperty(Changed);
			Word->GetSelectionPin()->DefaultValue = TEXT("Abc D");
			Next().Do(Word);
			Story.After(Word, TEXT("ABC d")).Say(TEXT("word"));
			Story.On(Word->GetDefaultPin()).Say(TEXT("no word"));
		}

		// Own function and event.
		for (const TCHAR* Value : { TEXT("21"), TEXT("0") })
		{
			UK2Node_CallFunction* Twice = Make.Own(TEXT("Twice"), { { TEXT("Value"), Value }, { TEXT("Label"), TEXT("label") } });
			Next().Do(Twice).Say(TEXT("double"), Pin(Twice, TEXT("Double"))).Say(TEXT("text"), Pin(Twice, TEXT("Text")));
		}
		Story.Do(Make.Own(TEXT("Tell"), { { TEXT("What"), TEXT("something") } })).Say(TEXT("after-event"));

		// Split vectors, and values in a text.
		UK2Node_VariableGet* Place = Make.Get(TEXT("Place"));
		GetDefault<UEdGraphSchema_K2>()->SplitPin(Place->GetValuePin());
		Story.Say(TEXT("y"), Pin(Place, TEXT("Place_Y")));
		UEdGraphNode* Length = Make.Call(Maths, TEXT("VSize"));
		GetDefault<UEdGraphSchema_K2>()->SplitPin(Pin(Length, TEXT("A")));
		Pin(Length, TEXT("A_X"))->DefaultValue = TEXT("2.0");
		Make.Link(Pin(Place, TEXT("Place_Z")), Pin(Length, TEXT("A_Y")));
		Story.Say(TEXT("length"), Pin(Length, TEXT("ReturnValue")));
		UK2Node_FormatText* Format = Make.Add<UK2Node_FormatText>();
		Format->GetFormatPin()->DefaultTextValue = FText::AsCultureInvariant(TEXT("{count} for {price}, {word} {missing} `{plain`}"));
		Format->PinDefaultValueChanged(Format->GetFormatPin());
		Make.Link(Make.Get(TEXT("Count"))->GetValuePin(), Pin(Format, TEXT("count")));
		Make.Link(Make.Get(TEXT("Price"))->GetValuePin(), Pin(Format, TEXT("price")));
		Make.Link(Make.Get(TEXT("Out"))->GetValuePin(), Pin(Make.Call(UKismetStringLibrary::StaticClass(), TEXT("Len")), TEXT("S")));
		UEdGraphNode* Word = Make.Call(UKismetTextLibrary::StaticClass(), TEXT("Conv_StringToText"), { { TEXT("InString"), TEXT("now") } });
		Make.Link(Pin(Word, TEXT("ReturnValue")), Pin(Format, TEXT("word")));
		Story.Say(TEXT("format"), Need(Format, FName(TEXT("Result"))));

		// A collapsed node.
		UK2Node_Composite* Composite = Make.Add<UK2Node_Composite>();
		Composite->GetEntryNode()->CreateUserDefinedPin(TEXT("In"), Type(FSchema::PC_Exec), EGPD_Output);
		Composite->GetEntryNode()->CreateUserDefinedPin(TEXT("Value"), Type(FSchema::PC_Int), EGPD_Output);
		Composite->GetExitNode()->CreateUserDefinedPin(TEXT("Done"), Type(FSchema::PC_Exec), EGPD_Input);
		Composite->GetExitNode()->CreateUserDefinedPin(TEXT("Next"), Type(FSchema::PC_Int), EGPD_Input);
		Composite->ReconstructNode();
		{
			FMaker Inner{ Make.World, Make.Blueprint, Composite->BoundGraph };
			FStory InnerStory{ Inner };
			InnerStory.After(Composite->GetEntryNode(), TEXT("In")).Say(TEXT("inside"), Pin(Composite->GetEntryNode(), TEXT("Value")));
			Inner.Link(InnerStory.Last, Pin(Composite->GetExitNode(), TEXT("Done")));
			UEdGraphNode* Sum = Inner.Call(Maths, TEXT("Add_IntInt"), { { TEXT("B"), TEXT("1") } });
			Inner.Link(Pin(Composite->GetEntryNode(), TEXT("Value")), Pin(Sum, TEXT("A")));
			Inner.Link(Pin(Sum, TEXT("ReturnValue")), Pin(Composite->GetExitNode(), TEXT("Next")));
		}
		Pin(Composite, TEXT("Value"))->DefaultValue = TEXT("41");
		Story.Do(Composite, TEXT("In")).After(Composite, TEXT("Done")).Say(TEXT("outside"), Pin(Composite, TEXT("Next")));
		// Enums: one of the old kind, and one that is a class.
		for (UEnum* Enum : { StaticEnum<EComponentMobility::Type>(), StaticEnum<EAttachmentRule>() })
		{
			const FString Name = Enum->GetName();
			FEdGraphPinType Kind = Type(FSchema::PC_Byte);
			Kind.PinSubCategoryObject = Enum;
			Variable(*Name, Kind, *Enum->GetNameStringByIndex(1));
			FKismetEditorUtilities::GenerateBlueprintSkeleton(Make.Blueprint, true);
			UK2Node_SwitchEnum* Switch = Make.Add<UK2Node_SwitchEnum>([&](UK2Node_SwitchEnum& One) { One.SetEnum(Enum); });
			Make.Link(Make.Get(*Name)->GetValuePin(), Switch->GetSelectionPin());
			Next().Do(Switch);
			for (int32 Index = 0; Index < 3; ++Index) Story.After(Switch, *Enum->GetNameStringByIndex(Index)).Say(*Enum->GetNameStringByIndex(Index));
			Next();
			for (const bool bSame : { true, false })
			{
				UK2Node_EnumEquality* Equal = bSame ? Make.Add<UK2Node_EnumEquality>() : Make.Add<UK2Node_EnumInequality>();
				Make.Link(Make.Get(*Name)->GetValuePin(), Pin(Equal, TEXT("A")));
				Pin(Equal, TEXT("B"))->DefaultValue = Enum->GetNameStringByIndex(1);
				Story.Say(TEXT("equal"), Pin(Equal, TEXT("ReturnValue")));
			}
		}
		// Select, by a number inside and outside of its options, by a Boolean and by an enum.
		const auto Choose = [&](UEdGraphPin* By, const TArray<const TCHAR*>& Options)
		{
			UEdGraphNode* Select = Make.Add<UK2Node_Select>();
			UEdGraphNode* Join = Make.Call(UKismetStringLibrary::StaticClass(), TEXT("Concat_StrStr"));
			Make.Link(By, Pin(Select, TEXT("Index")));
			Select->ReconstructNode(); // gets the options of an enum, as the editor does
			Make.Link(Need(Select, FSchema::PN_ReturnValue), Pin(Join, TEXT("A")));
			for (int32 Index = 0; Index < Options.Num(); Index += 2) Pin(Select, Options[Index])->DefaultValue = Options[Index + 1];
			Story.Say(TEXT("select"), Pin(Join, TEXT("ReturnValue")));
		};
		Next();
		for (const TCHAR* Value : { TEXT("0"), TEXT("1"), TEXT("5") })
		{
			Choose(Pin(Make.Call(UKismetSystemLibrary::StaticClass(), TEXT("MakeLiteralInt"), { { TEXT("Value"), Value } }), TEXT("ReturnValue")), { TEXT("Option 0"), TEXT("first"), TEXT("Option 1"), TEXT("second") });
		}
		for (const TCHAR* Value : { TEXT("true"), TEXT("false") })
		{
			Choose(Pin(Make.Call(UKismetSystemLibrary::StaticClass(), TEXT("MakeLiteralBool"), { { TEXT("Value"), Value } }), TEXT("ReturnValue")), { TEXT("Option 0"), TEXT("no"), TEXT("Option 1"), TEXT("yes") });
		}
		Choose(Make.Get(TEXT("EAttachmentRule"))->GetValuePin(), { TEXT("KeepRelative"), TEXT("relative"), TEXT("KeepWorld"), TEXT("world") });
		// Multi Gate: without and with a loop, with a start, and with a reset after the third time.
		for (const TCHAR* Settings : { TEXT("false -1"), TEXT("true -1"), TEXT("true 1"), TEXT("false 2 reset") })
		{
			TArray<FString> Parts2;
			FString(Settings).ParseIntoArrayWS(Parts2);
			UEdGraphNode* Repeat = Loop(TEXT("ForLoop"));
			Pin(Repeat, TEXT("LastIndex"))->DefaultValue = TEXT("7");
			UK2Node_MultiGate* Ways = Make.Add<UK2Node_MultiGate>();
			Ways->AddInputPin();
			Pin(Ways, TEXT("Loop"))->DefaultValue = Parts2[0];
			Pin(Ways, TEXT("StartIndex"))->DefaultValue = Parts2[1];
			Next().Do(Repeat).After(Repeat, TEXT("LoopBody")).Do(Ways);
			for (const TCHAR* Way : { TEXT("Out 0"), TEXT("Out 1"), TEXT("Out 2") })
			{
				Story.After(Ways, Way).Say(Way, Pin(Repeat, TEXT("Index")));
				if (Parts2.Num() > 2 && FCString::Strcmp(Way, TEXT("Out 1")) == 0) Story.Do(Ways, TEXT("Reset"));
			}
		}
		UE_LOG(LogTests, Display, TEXT("Flow has %d parts"), Part);
	}

	/** Runs the Level Blueprint in Unreal, and writes all its variables and its script for tests/blueprint.lua. */
	void Compare(FMaker& Make, const TCHAR* Name)
	{
		const FString Folder = FPaths::ProjectSavedDir() / TEXT("Blueprints");
		const FBDSMBlueprint Own(*Make.Blueprint);
		for (const FBDSMNodeProblem& One : Own.Problems) UE_LOG(LogTests, Error, TEXT("%s: %s %s"), Name, One.Node ? *One.Node->GetNodeTitle(ENodeTitleType::ListView).ToString() : TEXT(""), *One.Text);
		AActor* Actor = Make.World->SpawnActor(Make.Blueprint->GeneratedClass);
		check(Actor);
		{
			FEditorScriptExecutionGuard Allow;
			Actor->ProcessEvent(Actor->FindFunctionChecked(TEXT("ReceiveBeginPlay")), nullptr);
		}
		FString Text = TEXT("return {\n");
		for (const FBPVariableDescription& Variable : Make.Blueprint->NewVariables)
		{
			const FProperty* Property = FindFProperty<FProperty>(Actor->GetClass(), Variable.VarName);
			Text += FString::Printf(TEXT("    [\"%s\"] = %s,\n"), *Variable.VarName.ToString(), *FBDSMBlueprint::ToLua(Property, Property->ContainerPtrToValuePtr<void>(Actor)));
		}
		Text += TEXT("}\n");
		Actor->Destroy();
		const auto Save = [&](const FString& What, const TCHAR* Ending) { return FFileHelper::SaveStringToFile(What, *(Folder / Name + Ending), FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM); };
		if (!Save(TEXT("local B = nil\n") + Text, TEXT(".wanted.lua")) || !Save(Own.MakeScript(), TEXT(".lua"))) UE_LOG(LogTests, Error, TEXT("%s can't be saved"), Name);
	}

	// Each node of BDSM. tests/blueprint.lua plays a match with it, and tests/map.lua looks at its map.
	void Nodes(FMaker& Make)
	{
		UClass* const Own = UBDSMNodes::StaticClass();
		FEdGraphPinType Player = Type(UEdGraphSchema_K2::PC_Object);
		Player.PinSubCategoryObject = UBDSMPlayer::StaticClass();
		FBlueprintEditorUtils::AddMemberVariable(Make.Blueprint, TEXT("Visitor"), Player);
		// A node with something of the level, and one with a player.
		const auto With = [&](const TCHAR* Name, const TCHAR* Input, const TCHAR* Label)
		{
			UEdGraphNode* Node = Make.Call(Own, Name);
			Make.Link(Make.Actor(Label)->GetValuePin(), Need(Node, FName(Input)));
			return Node;
		};
		const auto PrintOf = [&](UEdGraphPin* Value)
		{
			UEdGraphNode* Node = Print(Make, TEXT(""));
			Make.Link(Value, Need(Node, FName(TEXT("InString"))));
			return Node;
		};
		const auto NameOf = [&](UEdGraphPin* Of)
		{
			UEdGraphNode* Node = Make.Call(Own, TEXT("GetPlayerName"));
			Make.Link(Of, Need(Node, FName(TEXT("Player"))));
			return Need(Node, UEdGraphSchema_K2::PN_ReturnValue);
		};
		const auto Out = [](UEdGraphNode* Node, const TCHAR* Name) { return Need(Node, FName(Name), EGPD_Output); };

		// The lamp and its light are attached to the platform, and so is a marker, which can't move.
		AActor* Platform = Make.Find(TEXT("Platform"));
		for (const TCHAR* Label : { TEXT("Lamp"), TEXT("NOCOL_Lamp"), TEXT("platform") }) Make.Find(Label)->AttachToActor(Platform, FAttachmentTransformRules::KeepWorldTransform);

		Make.Chain({ Make.Begin(), With(TEXT("SwitchZoneOff"), TEXT("Zone"), TEXT("yard")), With(TEXT("HideObject"), TEXT("Object"), TEXT("Panel")),
			Make.Call(Own, TEXT("PlaySoundForAll"), { { TEXT("Sound"), TEXT("bell.wav") } }) });

		UEdGraphNode* Crossed = Make.On(TEXT("crossed"), TEXT("OnEntered"));
		UEdGraphNode* Greet = Make.Call(Own, TEXT("ShowMessageToPlayer"));
		UEdGraphNode* Teleport = With(TEXT("TeleportPlayer"), TEXT("Marker"), TEXT("platform"));
		UEdGraphNode* Remember = Make.Set(TEXT("Visitor"));
		for (UEdGraphNode* Node : { Greet, Teleport }) Make.Link(Out(Crossed, TEXT("Player")), Need(Node, FName(TEXT("Player"))));
		Make.Link(NameOf(Out(Crossed, TEXT("Player"))), Need(Greet, FName(TEXT("Text"))));
		Make.Link(Out(Crossed, TEXT("Player")), Need(Remember, FName(TEXT("Visitor")), EGPD_Input));
		Make.Chain({ Crossed, Greet, Teleport, Remember, PrintOf(Need(With(TEXT("GetMarkerPlace"), TEXT("Marker"), TEXT("platform")), UEdGraphSchema_K2::PN_ReturnValue)) });

		UEdGraphNode* Used = Make.On(TEXT("open_east"), TEXT("OnUsed"));
		UEdGraphNode* Each = Make.Macro(TEXT("ForEachLoop"));
		Make.Link(Need(Make.Call(Own, TEXT("GetPlayers")), UEdGraphSchema_K2::PN_ReturnValue), Need(Each, FName(TEXT("Array"))));
		Make.Link(Need(Used, UEdGraphSchema_K2::PN_Then), Need(Each, FName(TEXT("Exec"))));
		UEdGraphNode* Same = Make.Call(UKismetMathLibrary::StaticClass(), TEXT("EqualEqual_ObjectObject"));
		Make.Link(Out(Each, TEXT("Array Element")), Need(Same, FName(TEXT("A"))));
		Make.Link(Make.Get(TEXT("Visitor"))->GetValuePin(), Need(Same, FName(TEXT("B"))));
		UK2Node_IfThenElse* IsVisitor = Make.Add<UK2Node_IfThenElse>();
		Make.Link(Need(Same, UEdGraphSchema_K2::PN_ReturnValue), IsVisitor->GetConditionPin());
		Make.Link(Each, TEXT("Loop Body"), IsVisitor);
		Make.Link(IsVisitor, UEdGraphSchema_K2::PN_Then, PrintOf(NameOf(Out(Each, TEXT("Array Element")))));
		UEdGraphNode* Open = With(TEXT("OpenGate"), TEXT("Gate"), TEXT("east"));
		UK2Node_IfThenElse* IsOpen = Make.Add<UK2Node_IfThenElse>();
		Make.Link(Need(With(TEXT("IsGateOpen"), TEXT("Gate"), TEXT("east")), UEdGraphSchema_K2::PN_ReturnValue), IsOpen->GetConditionPin());
		Make.Link(Each, TEXT("Completed"), Open);
		Make.Chain({ Open, IsOpen, With(TEXT("ShowObject"), TEXT("Object"), TEXT("Panel")), With(TEXT("SwitchZoneOn"), TEXT("Zone"), TEXT("yard")),
			Make.Call(Own, TEXT("StartScriptEvent"), { { TEXT("Name"), TEXT("extra") }, { TEXT("Value"), TEXT("yes") } }),
			Make.Call(Own, TEXT("ShowMessage"), { { TEXT("Text"), TEXT("Welcome.") } }), With(TEXT("CloseGate"), TEXT("Gate"), TEXT("east")) });

		UEdGraphNode* Joined = Make.On(TEXT("Settings"), TEXT("OnPlayerJoined"));
		UEdGraphNode* Valid = Make.Call(UKismetSystemLibrary::StaticClass(), TEXT("IsValid"));
		Make.Link(Make.Get(TEXT("Visitor"))->GetValuePin(), Need(Valid, FName(TEXT("Object"))));
		Make.Chain({ Joined, PrintOf(NameOf(Out(Joined, TEXT("Player")))), PrintOf(Need(Make.Call(Own, TEXT("GetNumberOfPlayers")), UEdGraphSchema_K2::PN_ReturnValue)), PrintOf(Need(Valid, UEdGraphSchema_K2::PN_ReturnValue)) });
		UEdGraphNode* Left = Make.On(TEXT("Settings"), TEXT("OnPlayerLeft"));
		UEdGraphNode* Still = Make.Call(UKismetSystemLibrary::StaticClass(), TEXT("IsValid"));
		Make.Link(Make.Get(TEXT("Visitor"))->GetValuePin(), Need(Still, FName(TEXT("Object"))));
		Make.Chain({ Left, PrintOf(Out(Left, TEXT("Name"))), PrintOf(Need(Still, UEdGraphSchema_K2::PN_ReturnValue)) });

		// Leaving a trigger, where players are, lights, and sounds at a place.
		UEdGraphNode* Gone = Make.On(TEXT("crossed"), TEXT("OnLeft"));
		const auto Of = [&](const TCHAR* Name)
		{
			UEdGraphNode* Node = Make.Call(Own, Name);
			Make.Link(Out(Gone, TEXT("Player")), Need(Node, FName(TEXT("Player"))));
			return Need(Node, UEdGraphSchema_K2::PN_ReturnValue);
		};
		UEdGraphNode* Bell = With(TEXT("PlaySoundAtMarker"), TEXT("Marker"), TEXT("platform"));
		Need(Bell, FName(TEXT("Sound")))->DefaultValue = TEXT("bell.wav");
		Need(Bell, FName(TEXT("Distance")))->DefaultValue = TEXT("1000.0");
		Make.Chain({ Gone, PrintOf(Of(TEXT("GetPlayerLocation"))), PrintOf(Of(TEXT("IsPlayerAlive"))), With(TEXT("TurnLightOff"), TEXT("Light"), TEXT("Sun")),
			PrintOf(Need(With(TEXT("IsLightOn"), TEXT("Light"), TEXT("Sun")), UEdGraphSchema_K2::PN_ReturnValue)), With(TEXT("TurnLightOn"), TEXT("Light"), TEXT("Sun")), Bell });

		// Timers: one again and again by its event, stopped for a second, and one by its name.
		UClass* const System = UKismetSystemLibrary::StaticClass();
		FEdGraphPinType Handle = Type(UEdGraphSchema_K2::PC_Struct);
		Handle.PinSubCategoryObject = FTimerHandle::StaticStruct();
		FBlueprintEditorUtils::AddMemberVariable(Make.Blueprint, TEXT("Clock"), Handle);
		UK2Node_CustomEvent* Ticks = Make.Add<UK2Node_CustomEvent>([](UK2Node_CustomEvent& One) { One.CustomFunctionName = TEXT("Ticks"); });
		UK2Node_CustomEvent* Later = Make.Add<UK2Node_CustomEvent>([](UK2Node_CustomEvent& One) { One.CustomFunctionName = TEXT("Later"); });
		Make.Chain({ Ticks, Print(Make, TEXT("tick")) });
		Make.Chain({ Later, Print(Make, TEXT("later")) });
		FKismetEditorUtilities::GenerateBlueprintSkeleton(Make.Blueprint, true);
		AActor* Watch = Make.World->SpawnActor<ABDSMButton>();
		Watch->SetActorLabel(TEXT("watch"));
		UEdGraphNode* SetTimer = Make.Call(System, TEXT("K2_SetTimerDelegate"), { { TEXT("Time"), TEXT("0.5") }, { TEXT("bLooping"), TEXT("true") } });
		Make.Link(Need(Ticks, FName(TEXT("OutputDelegate"))), Need(SetTimer, FName(TEXT("Delegate"))));
		UEdGraphNode* Keep = Make.Set(TEXT("Clock"));
		Make.Link(Need(SetTimer, UEdGraphSchema_K2::PN_ReturnValue), Need(Keep, FName(TEXT("Clock")), EGPD_Input));
		const auto OnClock = [&](const TCHAR* Name)
		{
			UEdGraphNode* Node = Make.Call(System, Name);
			Make.Link(Make.Get(TEXT("Clock"))->GetValuePin(), Need(Node, FName(TEXT("Handle"))));
			return Node;
		};
		const auto WaitFor = [&](const TCHAR* Seconds) { return Make.Call(System, TEXT("Delay"), { { TEXT("Duration"), Seconds } }); };
		Make.Chain({ Make.On(TEXT("watch"), TEXT("OnUsed")), SetTimer, Keep, Make.Call(System, TEXT("K2_SetTimer"), { { TEXT("FunctionName"), TEXT("Later") }, { TEXT("Time"), TEXT("0.7") } }),
			WaitFor(TEXT("1.8")), OnClock(TEXT("K2_PauseTimerHandle")), PrintOf(Need(OnClock(TEXT("K2_IsTimerPausedHandle")), UEdGraphSchema_K2::PN_ReturnValue)), WaitFor(TEXT("1.0")),
			OnClock(TEXT("K2_UnPauseTimerHandle")), PrintOf(Need(OnClock(TEXT("K2_IsTimerActiveHandle")), UEdGraphSchema_K2::PN_ReturnValue)), WaitFor(TEXT("0.6")),
			OnClock(TEXT("K2_ClearAndInvalidateTimerHandle")), PrintOf(Need(OnClock(TEXT("K2_IsValidTimerHandle")), UEdGraphSchema_K2::PN_ReturnValue)) });

		// A sequence: the ramp goes up 2 m in two seconds, then turns by 90 degrees in two more.
		ULevelSequence* Movie = NewObject<ULevelSequence>(Make.World, TEXT("BridgeMovie"));
		Movie->Initialize();
		UMovieScene* Scene = Movie->GetMovieScene();
		const FFrameRate Rate = Scene->GetTickResolution();
		const auto At = [&](double Seconds) { return Rate.AsFrameNumber(Seconds); };
		Scene->SetPlaybackRange(At(1), Rate.AsFrameNumber(4).Value);
		AActor* Ramp = Make.Find(TEXT("Ramp"));
		const FGuid Guid = Scene->AddPossessable(TEXT("Ramp"), Ramp->GetClass());
		Movie->BindPossessableObject(Guid, *Ramp, Make.World);
		UMovieScene3DTransformTrack* Track = Scene->AddTrack<UMovieScene3DTransformTrack>(Guid);
		UMovieSceneSection* Section = Track->CreateNewSection();
		Section->SetRange(TRange<FFrameNumber>::All());
		Track->AddSection(*Section);
		// The editor also starts with the actor's place.
		const TPair<const TCHAR*, double> Places[] = { { TEXT("Location.X"), Ramp->GetActorLocation().X }, { TEXT("Location.Y"), Ramp->GetActorLocation().Y }, { TEXT("Rotation.Y"), Ramp->GetActorRotation().Pitch } };
		for (const auto& Place : Places) Section->GetChannelProxy().GetChannelByName<FMovieSceneDoubleChannel>(Place.Key).Get()->SetDefault(Place.Value);
		const auto Keys = [&](const TCHAR* Name, double First, double Last, double From, double To)
		{
			FMovieSceneDoubleChannel* Channel = Section->GetChannelProxy().GetChannelByName<FMovieSceneDoubleChannel>(Name).Get();
			check(Channel);
			Channel->AddLinearKey(At(First), From);
			Channel->AddLinearKey(At(Last), To);
		};
		Keys(TEXT("Location.Z"), 1, 3, 95, 295);
		Keys(TEXT("Rotation.Z"), 3, 5, 0, 90);
		ALevelSequenceActor* Bridge = Make.World->SpawnActor<ALevelSequenceActor>();
		Bridge->SetActorLabel(TEXT("Bridge"));
		Bridge->SetSequence(Movie);
		AActor* Lever = Make.World->SpawnActor<ABDSMButton>();
		Lever->SetActorLabel(TEXT("lever"));
		Make.Chain({ Make.On(TEXT("lever"), TEXT("OnUsed")), With(TEXT("PlaySequence"), TEXT("Sequence"), TEXT("Bridge")), Print(Make, TEXT("over")), With(TEXT("StopSequence"), TEXT("Sequence"), TEXT("Bridge")) });

		// A character of the game, which stands on the platform. tests/made_up_list.tsv has its name.
		ABDSMCharacter* Guard = Make.World->SpawnActor<ABDSMCharacter>(FVector(-1575, 1000, 200), FRotator(0, 90, 0));
		Guard->SetActorLabel(TEXT("Guard"));
		Guard->Mesh = TEXT("/Game/C/SK_Guard");
		Guard->Animation = TEXT("/Game/C/A_Idle");
		Guard->AttachToActor(Platform, FAttachmentTransformRules::KeepWorldTransform);
		if (Guard->GetMeshes().Num() != 2 || Guard->GetAnimations().Num() != 2) UE_LOG(LogTests, Error, TEXT("The character has the wrong choices"));
		AActor* Call = Make.World->SpawnActor<ABDSMButton>();
		Call->SetActorLabel(TEXT("call"));
		UEdGraphNode* Wave = With(TEXT("PlayAnimation"), TEXT("Character"), TEXT("Guard"));
		Need(Wave, FName(TEXT("Animation")))->DefaultValue = TEXT("/Game/C/A_Idle");
		Need(Wave, FName(TEXT("bLoop")))->DefaultValue = TEXT("false");
		Make.Chain({ Make.On(TEXT("call"), TEXT("OnUsed")), Wave });

		// A button on the platform, which each wave locks and unlocks.
		AActor* Cabin = Make.World->SpawnActor<ABDSMButton>(FVector(-1575, 1000, 220), FRotator::ZeroRotator);
		Cabin->SetActorLabel(TEXT("cabin"));
		Cabin->AttachToActor(Platform, FAttachmentTransformRules::KeepWorldTransform);
		UEdGraphNode* NewWave = Make.On(TEXT("Settings"), TEXT("OnWaveStarted"));
		UEdGraphNode* Rename = With(TEXT("SetButtonText"), TEXT("Button"), TEXT("cabin"));
		Need(Rename, FName(TEXT("Text")))->DefaultValue = TEXT("GO UP");
		Make.Chain({ NewWave, PrintOf(Out(NewWave, TEXT("Wave"))), With(TEXT("LockButton"), TEXT("Button"), TEXT("cabin")), Rename, With(TEXT("UnlockButton"), TEXT("Button"), TEXT("cabin")),
			PrintOf(Need(Make.Call(Own, TEXT("GetCurrentWave")), UEdGraphSchema_K2::PN_ReturnValue)) });

		// Two rows of three meshes, turned by 90 degrees: 200 cm apart along their X, and side by side along Y.
		ABDSMGameAsset* Row = Make.World->SpawnActor<ABDSMGameAsset>(FVector(0, 5000, 0), FRotator(0, 90, 0));
		Row->SetActorLabel(TEXT("Row"));
		Row->Asset = TEXT("/Game/C/SM_Tile");
		Row->Size = FVector(100, 50.2, 5);
		Row->Repeat = FIntVector(3, 2, 1);
		Row->Step = FVector(200, 0, 0);

		// Movement: a button beside the first one, whose nodes go on when things have arrived.
		AActor* Button = Make.World->SpawnActor<ABDSMButton>();
		Button->SetActorLabel(TEXT("move"));
		UEdGraphNode* Lift = With(TEXT("MoveObject"), TEXT("Object"), TEXT("Platform"));
		Need(Lift, FName(TEXT("Offset")))->DefaultValue = TEXT("0,0,300");
		GetDefault<UEdGraphSchema_K2>()->SplitPin(Need(Lift, FName(TEXT("Turn"))));
		Need(Lift, FName(TEXT("Turn_Yaw")))->DefaultValue = TEXT("90.0");
		Need(Lift, FName(TEXT("Seconds")))->DefaultValue = TEXT("2.0");
		UEdGraphNode* Slide = With(TEXT("MoveObject"), TEXT("Object"), TEXT("east"));
		Need(Slide, FName(TEXT("Turn")))->DefaultValue = TEXT("0, -45, 0");
		Need(Slide, FName(TEXT("bSmooth")))->DefaultValue = TEXT("false");
		Make.Chain({ Make.On(TEXT("move"), TEXT("OnUsed")), Lift, Print(Make, TEXT("arrived")), Slide, With(TEXT("StopObject"), TEXT("Object"), TEXT("east")),
			PrintOf(Need(With(TEXT("IsObjectMoving"), TEXT("Object"), TEXT("Platform")), UEdGraphSchema_K2::PN_ReturnValue)), With(TEXT("MoveObjectBack"), TEXT("Object"), TEXT("Platform")) });
	}

	// What can't work: a function that isn't known, and a gate that is none.
	void Mistakes(FMaker& Make)
	{
		UEdGraphNode* Open = Make.Call(UBDSMNodes::StaticClass(), TEXT("OpenGate"));
		Make.Link(Make.Actor(TEXT("Floor"))->GetValuePin(), Need(Open, FName(TEXT("Gate"))));
		Make.Chain({ Make.On(TEXT("crossed"), TEXT("OnEntered")), Open, Make.Call(UKismetSystemLibrary::StaticClass(), TEXT("QuitGame")), Make.Call(UBDSMNodes::StaticClass(), TEXT("CloseGate")) });
		// Nodes of BDSM with something else than they need.
		UEdGraphNode* Hide = Make.Call(UBDSMNodes::StaticClass(), TEXT("HideObject"));
		Make.Link(Make.Actor(TEXT("east"))->GetValuePin(), Need(Hide, FName(TEXT("Object"))));
		UEdGraphNode* Show = Make.Call(UBDSMNodes::StaticClass(), TEXT("ShowObject"));
		Make.Link(Make.Actor(TEXT("platform"))->GetValuePin(), Need(Show, FName(TEXT("Object"))));
		UEdGraphNode* Zone = Make.Call(UBDSMNodes::StaticClass(), TEXT("SwitchZoneOn"));
		Make.Link(Make.Actor(TEXT("platform"))->GetValuePin(), Need(Zone, FName(TEXT("Zone"))));
		UEdGraphNode* Move = Make.Call(UBDSMNodes::StaticClass(), TEXT("MoveObject"));
		Make.Link(Make.Actor(TEXT("platform"))->GetValuePin(), Need(Move, FName(TEXT("Object"))));
		UEdGraphNode* Lock = Make.Call(UBDSMNodes::StaticClass(), TEXT("LockButton"));
		Make.Link(Make.Actor(TEXT("Floor"))->GetValuePin(), Need(Lock, FName(TEXT("Button"))));
		UEdGraphNode* Light = Make.Call(UBDSMNodes::StaticClass(), TEXT("TurnLightOff"));
		Make.Link(Make.Actor(TEXT("Floor"))->GetValuePin(), Need(Light, FName(TEXT("Light"))));
		ABDSMCharacter* Guard = Make.World->SpawnActor<ABDSMCharacter>();
		Guard->SetActorLabel(TEXT("Guard"));
		Guard->Mesh = TEXT("/Game/C/SK_Guard");
		UEdGraphNode* Bark = Make.Call(UBDSMNodes::StaticClass(), TEXT("PlayAnimation"), { { TEXT("Animation"), TEXT("/Game/C/A_Bark") } });
		Make.Link(Make.Actor(TEXT("Guard"))->GetValuePin(), Need(Bark, FName(TEXT("Character"))));
		Make.Chain({ Make.On(TEXT("open_east"), TEXT("OnUsed")), Hide, Show, Zone, Move, Lock, Light, Make.Call(UBDSMNodes::StaticClass(), TEXT("PlaySequence")), Bark, Make.Call(UKismetSystemLibrary::StaticClass(), TEXT("K2_SetTimer"), { { TEXT("Time"), TEXT("1.0") } }), Make.Call(UBDSMNodes::StaticClass(), TEXT("TeleportPlayer")),
			Make.Call(UBDSMNodes::StaticClass(), TEXT("PlaySoundForAll"), { { TEXT("Sound"), TEXT("gone.wav") } }) });
		// Every frame, and a function that isn't known behind a macro.
		UK2Node_Event* Tick = Make.Add<UK2Node_Event>([](UK2Node_Event& One)
		{
			One.EventReference.SetExternalMember(TEXT("ReceiveTick"), AActor::StaticClass());
			One.bOverrideFunction = true;
		});
		UEdGraphNode* Once = Make.Macro(TEXT("DoOnce"));
		Make.Link(Need(Tick, UEdGraphSchema_K2::PN_Then), Make.Call(UBDSMNodes::StaticClass(), TEXT("ShowMessage"))->FindPinChecked(UEdGraphSchema_K2::PN_Execute));
		Make.Link(Need(Make.Begin(), UEdGraphSchema_K2::PN_Then), Once->Pins[0]);
		UEdGraphNode* Actor = Make.Call(UKismetSystemLibrary::StaticClass(), TEXT("ExecuteConsoleCommand"));
		Make.Link(Need(Once, FName(TEXT("Completed"))), Need(Actor, UEdGraphSchema_K2::PN_Execute));
	}
}

int32 UMakeBlueprintsCommandlet::Main(const FString& Params)
{
	const TPair<const TCHAR*, void (*)(FMaker&)> Levels[] = { { TEXT("Template"), &Template }, { TEXT("Zombies"), &Zombies }, { TEXT("Trial"), &Trial }, { TEXT("Functions"), &Functions }, { TEXT("Flow"), &Flow }, { TEXT("Nodes"), &Nodes }, { TEXT("Mistakes"), &Mistakes } };
	FString Only;
	int32 Failed = 0;
	FParse::Value(*Params, TEXT("Only="), Only);
	for (const auto& Level : Levels)
	{
		// make_template.sh asks for the templates, which change that level.
		const bool bTemplate = Level.Value == &Template || Level.Value == &Zombies;
		if (bTemplate ? Only != Level.Key : !Only.IsEmpty() && Only != Level.Key) continue;
		const FString From = bTemplate ? TEXT("/Game/Levels/Map") : TEXT("/Game/Example/Example");
		UWorld* World = UEditorLoadingAndSavingUtils::LoadMap(From);
		if (!World) return 1;
		ULevelScriptBlueprint* Blueprint = World->PersistentLevel->GetLevelScriptBlueprint();
		FMaker Make{ World, Blueprint, FBlueprintEditorUtils::FindEventGraph(Blueprint) };
		if (!bTemplate) CastChecked<ABDSMMapSettings>(Make.Find(TEXT("Settings")))->Id = FString(TEXT("blueprint-")) + FString(Level.Key).ToLower();
		Level.Value(Make);
		FCompilerResultsLog Results;
		FKismetEditorUtilities::CompileBlueprint(Blueprint, EBlueprintCompileOptions::SkipGarbageCollection, &Results);
		for (const auto& Message : Results.Messages) UE_LOG(LogTests, Display, TEXT("%s: %s"), Level.Key, *Message->ToText().ToString());
		if (Level.Value == &Functions || Level.Value == &Flow) Compare(Make, Level.Key);
		if (Level.Value == &Nodes && !FFileHelper::SaveStringToFile(FBDSMBlueprint(*Blueprint).MakeScript(), *(FPaths::ProjectSavedDir() / TEXT("Blueprints/Nodes.lua")), FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM))
		{
			UE_LOG(LogTests, Error, TEXT("Nodes can't be saved"));
			++Failed;
		}
		const FString Path = bTemplate ? From : FString(TEXT("/Game/Tests/")) + Level.Key;
		UE_LOG(LogTests, Display, TEXT("%s: %d errors, %d warnings, saved: %d"), Level.Key, Results.NumErrors, Results.NumWarnings, UEditorLoadingAndSavingUtils::SaveMap(World, Path));
		const int32 Wanted = Level.Value == &Mistakes ? 16 : 0;
		if (Results.NumErrors != Wanted) UE_LOG(LogTests, Error, TEXT("%s should have %d errors"), Level.Key, Wanted);
		Failed += Results.NumErrors != Wanted;
	}
	GLog->Flush();
	FPlatformMisc::RequestExitWithStatus(true, Failed);
	return Failed;
}

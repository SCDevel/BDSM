#include "MakeBlueprintsCommandlet.h"

#include "BDSMActors.h"
#include "BDSMBlueprint.h"
#include "BDSMBlueprintFunctions.h"
#include "BDSMNodes.h"
#include "BlueprintActionDatabase.h"
#include "BlueprintActionFilter.h"
#include "BlueprintBoundEventNodeSpawner.h"
#include "BlueprintFunctionNodeSpawner.h"
#include "BlueprintGraphModule.h"
#include "BlueprintNodeSpawner.h"
#include "BlueprintVariableNodeSpawner.h"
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

	/** Puts nodes into columns, in blocks with a comment around each. */
	struct FLayout
	{
		struct FStep
		{
			UEdGraphNode* Node;
			const TCHAR* Actor = nullptr; // what of the level it needs
		};

		FMaker& Make;
		int32 Top = 0;
		int32 Right = 0;
		int32 Bottom = 0;
		static constexpr int32 Column = 360;
		static constexpr int32 Line = 120;

		template <typename T> T* Put(T* Node, double AtColumn, double AtLine)
		{
			Node->NodePosX = FMath::RoundToInt32(AtColumn * Column);
			Node->NodePosY = Top + FMath::RoundToInt32(AtLine * Line);
			Right = FMath::Max(Right, Node->NodePosX + Column);
			Bottom = FMath::Max(Bottom, Node->NodePosY + Line);
			return Node;
		}

		/** Goes on from a white wire: each node in a column of its own, with what it needs below it. Returns the last one. */
		UEdGraphNode* Chain(UEdGraphPin* From, double AtColumn, double AtLine, const TArray<FStep>& Steps)
		{
			const auto Wire = [](const UEdGraphNode* Node, EEdGraphPinDirection Side)
			{
				UEdGraphPin* const* Pin = Node->Pins.FindByPredicate([&](const UEdGraphPin* One) { return One->Direction == Side && One->PinType.PinCategory == UEdGraphSchema_K2::PC_Exec && !One->bHidden; });
				return Pin ? *Pin : nullptr;
			};
			for (const FStep& Step : Steps)
			{
				Put(Step.Node, AtColumn, AtLine);
				if (From) Make.Link(From, Wire(Step.Node, EGPD_Input));
				From = Wire(Step.Node, EGPD_Output);
				if (Step.Actor)
				{
					UEdGraphPin* const* Pin = Step.Node->Pins.FindByPredicate([](const UEdGraphPin* One) { return One->Direction == EGPD_Input && One->PinType.PinCategory == UEdGraphSchema_K2::PC_Object && !One->bHidden; });
					UK2Node_Literal* Actor = Put(Make.Actor(Step.Actor), AtColumn, AtLine + (Step.Node->Pins.Num() > 6 ? 2.6 : 1.3));
					Make.Link(Actor->GetValuePin(), *Pin);
				}
				AtColumn += 1;
			}
			return Steps.Last().Node;
		}

		/** Ends the block. */
		void Note(const TCHAR* Text)
		{
			UEdGraphNode_Comment* Comment = Make.Add<UEdGraphNode_Comment>();
			Comment->NodePosX = -60;
			Comment->NodePosY = Top - 110;
			Comment->NodeWidth = Right + 60;
			Comment->NodeHeight = Bottom - Top + 150;
			Comment->NodeComment = Text;
			Top = Bottom + 220;
			Right = 0;
		}
	};

	// The underground facility of Tools/facility.py.
	void Zombies(FMaker& Make)
	{
		using FSchema = UEdGraphSchema_K2;
		UClass* const Own = UBDSMNodes::StaticClass();
		UClass* const Maths = UKismetMathLibrary::StaticClass();
		FLayout Layout{ Make };
		const auto Pin = [](UEdGraphNode* Node, const TCHAR* Name, EEdGraphPinDirection Side = EGPD_MAX) { return Need(Node, FName(Name), Side); };
		const auto Result = [](UEdGraphNode* Node) { return Need(Node, FSchema::PN_ReturnValue); };
		const auto Variable = [&](const TCHAR* Name, const FEdGraphPinType& Kind, const TCHAR* Text)
		{
			FBlueprintEditorUtils::AddMemberVariable(Make.Blueprint, Name, Kind);
			FBlueprintEditorUtils::SetBlueprintVariableMetaData(Make.Blueprint, Name, nullptr, TEXT("tooltip"), Text);
		};
		Variable(TEXT("Running"), Type(FSchema::PC_Int, EPinContainerType::Array), TEXT("The numbers of the generators that run."));
		Variable(TEXT("Power"), Type(FSchema::PC_Boolean), TEXT("Whether the elevator has power: generators 1 to 4 run."));
		Variable(TEXT("LiftUp"), Type(FSchema::PC_Boolean), TEXT("Whether the elevator is on the ground floor."));
		Variable(TEXT("LiftMoving"), Type(FSchema::PC_Boolean), TEXT("Whether the elevator is on its way."));
		Variable(TEXT("NextFailure"), Type(FSchema::PC_Int), TEXT("The wave in which the next generator stops. 0: none yet."));
		Variable(TEXT("Failed"), Type(FSchema::PC_Int), TEXT("The number of the generator that stopped last."));
		Variable(TEXT("CourtyardReached"), Type(FSchema::PC_Boolean), TEXT("Whether a player was in the courtyard."));

		const auto Event = [&](const TCHAR* Name, const TArray<const TCHAR*>& Numbers = {})
		{
			UK2Node_CustomEvent* Node = Make.Add<UK2Node_CustomEvent>([&](UK2Node_CustomEvent& One) { One.CustomFunctionName = Name; });
			for (const TCHAR* Number : Numbers) Node->CreateUserDefinedPin(Number, Type(FSchema::PC_Int), EGPD_Output);
			return Node;
		};
		UEdGraphNode* const StartGenerator = Event(TEXT("StartGenerator"), { TEXT("Number"), TEXT("FromWave") });
		UEdGraphNode* const CheckProgress = Event(TEXT("CheckProgress"));
		UEdGraphNode* const UpdateElevator = Event(TEXT("UpdateElevator"));
		UEdGraphNode* const Ride = Event(TEXT("Ride"));
		UEdGraphNode* const StopGenerator = Event(TEXT("StopGenerator"));
		FKismetEditorUtilities::GenerateBlueprintSkeleton(Make.Blueprint, true);

		// What the blocks have in common. Values are left of and below the node that uses them.
		const auto Node = [&](const TCHAR* Name, const TMap<FString, FString>& Values = {}) { return Make.Call(Own, Name, Values); };
		const auto Message = [&](const TCHAR* Text) { return Node(TEXT("ShowMessage"), { { TEXT("Text"), Text } }); };
		const auto Text = [&](const TCHAR* Words) { return Node(TEXT("SetButtonText"), { { TEXT("Text"), Words } }); };
		const auto Numbered = [](const TCHAR* Start, int32 Number) { return FString::Printf(TEXT("%s%d"), Start, Number); };
		const auto Get = [&](const TCHAR* Name, double Column, double Line) { return Layout.Put(Make.Get(Name), Column, Line)->GetValuePin(); };
		const auto Maths2 = [&](const TCHAR* Name, UEdGraphPin* A, UEdGraphPin* B, const TCHAR* Value, double Column, double Line)
		{
			UEdGraphNode* One = Layout.Put(Make.Call(Maths, Name), Column, Line);
			Make.Link(A, Pin(One, TEXT("A")));
			if (B) Make.Link(B, Pin(One, TEXT("B"))); else Pin(One, TEXT("B"))->DefaultValue = Value;
			return Result(One);
		};
		const auto List = [&](const TCHAR* Name, double Column, double Line)
		{
			UK2Node_CallFunction* One = Make.Add<UK2Node_CallArrayFunction>([&](UK2Node_CallArrayFunction& Set) { Set.SetFromFunction(UKismetArrayLibrary::StaticClass()->FindFunctionByName(Name)); });
			Layout.Put(One, Column, Line);
			Make.Link(Get(TEXT("Running"), Column - 0.6, Line + 0.4), Pin(One, TEXT("TargetArray")));
			return One;
		};
		const auto Runs = [&](const TCHAR* Number, double Column, double Line)
		{
			UEdGraphNode* One = List(TEXT("Array_Contains"), Column, Line);
			Pin(One, TEXT("ItemToFind"))->DefaultValue = Number;
			return Result(One);
		};
		const auto Branch = [&](UEdGraphPin* Condition)
		{
			UK2Node_IfThenElse* One = Make.Add<UK2Node_IfThenElse>();
			Make.Link(Condition, One->GetConditionPin());
			return One;
		};
		const auto Sequence = [&](int32 Count)
		{
			UK2Node_ExecutionSequence* One = Make.Add<UK2Node_ExecutionSequence>();
			for (int32 Index = 2; Index < Count; ++Index) One->AddInputPin();
			return One;
		};
		const auto Switch = [&](UEdGraphPin* Value, int32 First, int32 Count)
		{
			UK2Node_SwitchInteger* One = Make.Add<UK2Node_SwitchInteger>([&](UK2Node_SwitchInteger& Set) { Set.StartIndex = First; });
			for (int32 Index = 0; Index < Count; ++Index) One->AddPinToSwitchNode();
			Make.Link(Value, One->GetSelectionPin());
			return One;
		};
		/** A message with the number of a generator, and maybe a wave. It must have its place before its wires, for the node between them. */
		const auto NumberedMessage = [&](const TCHAR* Format, UEdGraphPin* Number, UEdGraphPin* Wave, double Column, double Line)
		{
			UEdGraphNode* Show = Layout.Put(Message(TEXT("")), Column, Line);
			UK2Node_FormatText* Words = Layout.Put(Make.Add<UK2Node_FormatText>(), Column - 1.1, Line + 1);
			Words->GetFormatPin()->DefaultTextValue = FText::AsCultureInvariant(Format);
			Words->PinDefaultValueChanged(Words->GetFormatPin());
			Make.Link(Number, Pin(Words, TEXT("Number")));
			if (Wave) Make.Link(Wave, Pin(Words, TEXT("Wave")));
			Make.Link(Pin(Words, TEXT("Result")), Pin(Show, TEXT("Text")));
			return Show;
		};
		/** Sets NextFailure to 2 to 4 waves from now. */
		const auto PlanFailure = [&](double Column, double Line)
		{
			UEdGraphNode* Random = Layout.Put(Make.Call(Maths, TEXT("RandomIntegerInRange"), { { TEXT("Min"), TEXT("2") }, { TEXT("Max"), TEXT("4") } }), Column - 1, Line + 2.2);
			UEdGraphNode* Now = Layout.Put(Node(TEXT("GetCurrentWave")), Column - 1, Line + 1.4);
			UEdGraphNode* Set = Layout.Put(Make.Set(TEXT("NextFailure")), Column, Line);
			Make.Link(Maths2(TEXT("Add_IntInt"), Result(Now), Result(Random), nullptr, Column - 0.35, Line + 1.6), Pin(Set, TEXT("NextFailure"), EGPD_Input));
			return Set;
		};
		/** Opens or closes both halves of a door at the same time. Returns the last node, which goes on when they have arrived. */
		const auto Door = [&](UEdGraphPin* From, const TCHAR* Left, const TCHAR* Right, bool bOpen, double Column, double Line)
		{
			UEdGraphNode* Both = Sequence(2);
			Layout.Chain(From, Column, Line, { { Both } });
			const auto Half = [&](const TCHAR* Offset)
			{
				return bOpen ? Node(TEXT("MoveObject"), { { TEXT("Offset"), Offset }, { TEXT("Seconds"), TEXT("1.0") } }) : Node(TEXT("MoveObjectBack"), { { TEXT("Seconds"), TEXT("1.0") } });
			};
			Layout.Chain(Pin(Both, TEXT("then_0")), Column + 0.7, Line, { { Half(TEXT("0,-75,0")), Left } });
			return Layout.Chain(Pin(Both, TEXT("then_1")), Column + 1.7, Line + 0.4, { { Half(TEXT("0,75,0")), Right } });
		};

		// The start.
		TArray<FLayout::FStep> Start = { { Make.Begin() } };
		for (const TCHAR* Zone : { TEXT("basement_east"), TEXT("lounge"), TEXT("reception"), TEXT("courtyard") }) Start.Add({ Node(TEXT("SwitchZoneOff")), Zone });
		UEdGraphNode* const Zones = Layout.Chain(nullptr, 0, 0, Start);
		TArray<FString> Lights, Generators, StartTexts, RestartTexts;
		for (int32 Number = 1; Number <= 6; ++Number)
		{
			Lights.Add(Numbered(TEXT("light_"), Number));
			Generators.Add(Numbered(TEXT("generator_"), Number));
			StartTexts.Add(Numbered(TEXT("START GENERATOR "), Number));
			RestartTexts.Add(Numbered(TEXT("RESTART GENERATOR "), Number));
		}
		Start.Empty();
		for (const FString& Light : Lights) Start.Add({ Node(TEXT("TurnLightOff")), *Light });
		Layout.Chain(Need(Zones, FSchema::PN_Then), 5, 0, Start);
		Layout.Note(TEXT("At the start, zombies appear only in the west of the basement, and the lights of the generators are off."));

		// The buttons at the generators.
		const TCHAR* const FromWave[] = { TEXT("0"), TEXT("2"), TEXT("3"), TEXT("4"), TEXT("0"), TEXT("0") };
		for (int32 Index = 0; Index < 6; ++Index)
		{
			Layout.Chain(nullptr, 0, Index * 1.7, { { Make.On(*Generators[Index], TEXT("OnUsed")) }, { Make.Own(TEXT("StartGenerator"), { { TEXT("Number"), FString::FromInt(Index + 1) }, { TEXT("FromWave"), FromWave[Index] } }) } });
		}
		Layout.Note(TEXT("The buttons at the generators. From Wave: the first wave in which a player can start it."));

		// Starting a generator.
		{
			UEdGraphPin* Number = Pin(StartGenerator, TEXT("Number"));
			UEdGraphPin* Wave = Pin(StartGenerator, TEXT("FromWave"));
			Layout.Put(StartGenerator, 0, 0);
			UK2Node_IfThenElse* Early = Branch(Maths2(TEXT("GreaterEqual_IntInt"), Result(Layout.Put(Node(TEXT("GetCurrentWave")), 0, 1.6)), Wave, nullptr, 0.7, 1.4));
			UEdGraphNode* Add = List(TEXT("Array_AddUnique"), 2, 0);
			Make.Link(Number, Pin(Add, TEXT("NewItem")));
			UEdGraphNode* Parts = Sequence(2);
			Layout.Chain(Need(StartGenerator, FSchema::PN_Then), 1.2, 0, { { Early } });
			Layout.Chain(Early->GetThenPin(), 2.2, 0, { { Add }, { Parts } });
			UK2Node_SwitchInteger* Which = Switch(Number, 1, 6);
			Layout.Chain(Pin(Parts, TEXT("then_0")), 4.2, 0, { { Which } });
			for (int32 Index = 0; Index < 6; ++Index)
			{
				Layout.Chain(Pin(Which, *FString::FromInt(Index + 1)), 5.2, Index * 2.1, { { Node(TEXT("LockButton")), *Generators[Index] }, { Node(TEXT("TurnLightOn")), *Lights[Index] } });
			}
			UEdGraphNode* Tell = NumberedMessage(TEXT("Generator {Number} is running."), Number, nullptr, 8.4, 0);
			Layout.Chain(Pin(Parts, TEXT("then_1")), 8.4, 0, { { Tell }, { Make.Own(TEXT("CheckProgress")) } });
			Layout.Chain(Early->GetElsePin(), 3.3, 4, { { NumberedMessage(TEXT("Generator {Number} works from wave {Wave}."), Number, Wave, 3.3, 4) } });
		}
		Layout.Note(TEXT("Starts a generator: its button disappears and its light goes on. If it is too early, a message tells from which wave it works."));

		// What the generators open.
		{
			UEdGraphNode* Parts = Sequence(3);
			Layout.Chain(nullptr, 0, 0, { { CheckProgress }, { Make.Own(TEXT("UpdateElevator")) }, { Parts } });
			Layout.Chain(Pin(Parts, TEXT("then_0")), 4, 0, { { Branch(Runs(TEXT("2"), 3.1, 1)) }, { Make.Macro(TEXT("DoOnce")) }, { Node(TEXT("OpenGate")), TEXT("gate_east") }, { Node(TEXT("SwitchZoneOn")), TEXT("basement_east") },
				{ Node(TEXT("SwitchZoneOff")), TEXT("basement_west_sides") }, { Message(TEXT("The gate to the east side is open.")) } });
			UEdGraphNode* Plan = PlanFailure(6, 3);
			UEdGraphNode* Ready = Layout.Chain(Pin(Parts, TEXT("then_1")), 4, 3, { { Branch(Get(TEXT("Power"), 3.4, 4)) }, { Make.Macro(TEXT("DoOnce")) }, { Plan }, { Node(TEXT("OpenGate")), TEXT("gate_stairs") },
				{ Node(TEXT("SwitchZoneOn")), TEXT("lounge") }, { Node(TEXT("SwitchZoneOn")), TEXT("reception") }, { Message(TEXT("The elevator has power, and the stairs are open.")) } });
			Door(Need(Ready, FSchema::PN_Then), TEXT("door_basement_left"), TEXT("door_basement_right"), true, 12, 3);
			UEdGraphPin* Both = Maths2(TEXT("BooleanAND"), Runs(TEXT("5"), 2.6, 8), Runs(TEXT("6"), 2.6, 9.4), nullptr, 3.5, 8.4);
			Layout.Chain(Pin(Parts, TEXT("then_2")), 4, 7.2, { { Branch(Both) }, { Make.Macro(TEXT("DoOnce")) }, { Node(TEXT("OpenGate")), TEXT("gate_exit") }, { Node(TEXT("SwitchZoneOn")), TEXT("courtyard") },
				{ Message(TEXT("The way to the courtyard is open.")) } });
		}
		Layout.Note(TEXT("What the generators open, once each: 2 the east side, 1 to 4 the elevator and the stairs, 5 and 6 the courtyard. Zombies then use fewer ways into the west side. From generator 4 on, generators can stop."));

		// The buttons of the elevator.
		{
			UEdGraphPin* All = nullptr;
			for (int32 Index = 0; Index < 4; ++Index)
			{
				UEdGraphPin* One = Runs(*FString::FromInt(Index + 1), -0.1 + 0.6, 1.4 + Index * 1.3);
				All = All ? Maths2(TEXT("BooleanAND"), All, One, nullptr, 1.1 + Index * 0.35, 1.2 + Index * 1.2) : One;
			}
			UEdGraphNode* SetPower = Make.Set(TEXT("Power"));
			Make.Link(All, Pin(SetPower, TEXT("Power"), EGPD_Input));
			UK2Node_IfThenElse* Moving = Branch(Get(TEXT("LiftMoving"), 2.6, 1.2));
			UK2Node_IfThenElse* Powered = Branch(Get(TEXT("Power"), 3.6, 1.2));
			Layout.Chain(nullptr, 0, 0, { { UpdateElevator } });
			Layout.Chain(Need(UpdateElevator, FSchema::PN_Then), 2, 0, { { SetPower }, { Moving } });
			Layout.Chain(Moving->GetElsePin(), 4, 0, { { Powered } });
			UEdGraphNode* Choose = Layout.Put(Make.Add<UK2Node_Select>(), 4.3, 1.9);
			Make.Link(Get(TEXT("LiftUp"), 3.7, 2.7), Pin(Choose, TEXT("Index")));
			UEdGraphNode* Floor = Text(TEXT(""));
			Make.Link(Result(Choose), Pin(Floor, TEXT("Text")));
			Pin(Choose, TEXT("Option 0"))->DefaultValue = TEXT("GO UP");
			Pin(Choose, TEXT("Option 1"))->DefaultValue = TEXT("GO DOWN");
			UK2Node_IfThenElse* Up = Branch(Get(TEXT("LiftUp"), 8.4, 1.2));
			Layout.Chain(Powered->GetThenPin(), 5.4, 0, { { Floor, TEXT("elevator_button") }, { Node(TEXT("UnlockButton")), TEXT("elevator_button") },
				{ Text(TEXT("CALL THE ELEVATOR")), TEXT("call_basement") }, { Text(TEXT("CALL THE ELEVATOR")), TEXT("call_ground") }, { Up } });
			Layout.Chain(Up->GetThenPin(), 10.4, 0, { { Node(TEXT("UnlockButton")), TEXT("call_basement") }, { Node(TEXT("LockButton")), TEXT("call_ground") } });
			Layout.Chain(Up->GetElsePin(), 10.4, 2.2, { { Node(TEXT("UnlockButton")), TEXT("call_ground") }, { Node(TEXT("LockButton")), TEXT("call_basement") } });
			TArray<FLayout::FStep> Off;
			for (const TCHAR* One : { TEXT("elevator_button"), TEXT("call_basement"), TEXT("call_ground") }) Off.Append({ { Text(TEXT("ELEVATOR: NO POWER")), One }, { Node(TEXT("UnlockButton")), One } });
			Layout.Chain(Powered->GetElsePin(), 5.4, 4.8, Off);
		}
		Layout.Note(TEXT("Shows on the buttons of the elevator what they do now. The one on the floor where the elevator is disappears. On its way, nothing changes: Ride asks again when it has arrived."));

		// The ride.
		{
			const TCHAR* const Buttons[] = { TEXT("elevator_button"), TEXT("call_basement"), TEXT("call_ground") };
			for (int32 Index = 0; Index < 3; ++Index) Layout.Chain(nullptr, 0, 1.8 + Index * 1.5, { { Make.On(Buttons[Index], TEXT("OnUsed")) }, { Make.Own(TEXT("Ride")) } });
			UK2Node_IfThenElse* Powered = Branch(Get(TEXT("Power"), 1.5, 1.1));
			Layout.Chain(nullptr, 0, 0, { { Ride } });
			Layout.Chain(Need(Ride, FSchema::PN_Then), 2.2, 0, { { Powered } });
			Layout.Chain(Powered->GetElsePin(), 3.2, 3.6, { { Message(TEXT("The elevator has no power. Generators 1 to 4 must run.")) } });
			TArray<FLayout::FStep> Lock = { { Make.Set(TEXT("LiftMoving"), TEXT("true")) } };
			for (const TCHAR* One : Buttons) Lock.Add({ Node(TEXT("LockButton")), One });
			UK2Node_IfThenElse* Up = Branch(Get(TEXT("LiftUp"), 6.6, 1.3));
			Lock.Add({ Up });
			Layout.Chain(Powered->GetThenPin(), 3.2, 0, Lock);
			const auto Travel = [&](UEdGraphPin* From, bool bUp, double Line)
			{
				const TCHAR* const Basement[] = { TEXT("door_basement_left"), TEXT("door_basement_right") };
				const TCHAR* const Ground[] = { TEXT("door_ground_left"), TEXT("door_ground_right") };
				const TCHAR* const* Leave = bUp ? Basement : Ground;
				const TCHAR* const* Reach = bUp ? Ground : Basement;
				UEdGraphNode* Closed = Door(From, Leave[0], Leave[1], false, 8.4, Line);
				UEdGraphNode* Go = bUp ? Node(TEXT("MoveObject"), { { TEXT("Offset"), TEXT("0,0,400") }, { TEXT("Seconds"), TEXT("5.0") } }) : Node(TEXT("MoveObjectBack"), { { TEXT("Seconds"), TEXT("5.0") } });
				Layout.Chain(Need(Closed, FSchema::PN_Then), 11.2, Line, { { Go, TEXT("elevator") } });
				UEdGraphNode* Opened = Door(Need(Go, FSchema::PN_Then), Reach[0], Reach[1], true, 12.3, Line);
				return Layout.Chain(Need(Opened, FSchema::PN_Then), 15.2, Line, { { Make.Set(TEXT("LiftUp"), bUp ? TEXT("true") : TEXT("false")) } });
			};
			UEdGraphNode* Below = Travel(Up->GetThenPin(), false, 0);
			UEdGraphNode* Above = Travel(Up->GetElsePin(), true, 4);
			UEdGraphNode* Arrived = Make.Set(TEXT("LiftMoving"), TEXT("false"));
			Layout.Chain(Need(Below, FSchema::PN_Then), 16.3, 1.6, { { Arrived }, { Make.Own(TEXT("UpdateElevator")) } });
			Make.Link(Above, FSchema::PN_Then, Arrived);
		}
		Layout.Note(TEXT("A ride: both halves of the door close, the elevator goes to the other floor, and the door there opens. Each of these nodes goes on when the movement is over. Until then, the buttons are gone."));

		// Waves.
		{
			UEdGraphNode* Wave = Make.On(TEXT("Settings"), TEXT("OnWaveStarted"));
			UEdGraphPin* Number = Pin(Wave, TEXT("Wave"));
			UEdGraphNode* Parts = Sequence(4);
			Layout.Chain(nullptr, 0, 0, { { Wave }, { Parts } });
			UK2Node_SwitchInteger* Which = Switch(Number, 2, 3);
			Layout.Chain(Pin(Parts, TEXT("then_0")), 3.4, 0, { { Which } });
			for (int32 Index = 1; Index < 4; ++Index) Layout.Chain(Pin(Which, *FString::FromInt(Index + 1)), 4.6, (Index - 1) * 2.1, { { Text(*StartTexts[Index]), *Generators[Index] } });
			UEdGraphPin* Planned = Maths2(TEXT("Greater_IntInt"), Get(TEXT("NextFailure"), 1, 7.6), nullptr, TEXT("0"), 1.7, 7.2);
			UEdGraphPin* Due = Maths2(TEXT("GreaterEqual_IntInt"), Number, Get(TEXT("NextFailure"), 1, 8.8), nullptr, 1.7, 8.4);
			// Not in wave 10, when the help fails to arrive. A generator that is due then stops in the next wave.
			UEdGraphPin* Other = Maths2(TEXT("NotEqual_IntInt"), Number, nullptr, TEXT("10"), 2.6, 8.8);
			UEdGraphPin* Both = Maths2(TEXT("BooleanAND"), Planned, Due, nullptr, 2.6, 7.6);
			Layout.Chain(Pin(Parts, TEXT("then_1")), 4.1, 6.8, { { Branch(Maths2(TEXT("BooleanAND"), Both, Other, nullptr, 3.3, 8)) }, { Make.Own(TEXT("StopGenerator")) } });
			UEdGraphPin* Ten = Maths2(TEXT("EqualEqual_IntInt"), Number, nullptr, TEXT("10"), 1.7, 10.4);
			Layout.Chain(Pin(Parts, TEXT("then_2")), 3.4, 10, { { Branch(Maths2(TEXT("BooleanAND"), Ten, Get(TEXT("CourtyardReached"), 1.6, 11.6), nullptr, 2.6, 10.8)) }, { Message(TEXT("Help has failed to arrive. Good luck.")) } });
			UK2Node_FormatText* Words = Layout.Put(Make.Add<UK2Node_FormatText>(), 2.4, 14);
			Words->GetFormatPin()->DefaultTextValue = FText::AsCultureInvariant(TEXT("WAVE {Wave}"));
			Words->PinDefaultValueChanged(Words->GetFormatPin());
			Make.Link(Number, Pin(Words, TEXT("Wave")));
			TArray<FLayout::FStep> Screens;
			for (const TCHAR* One : { TEXT("screen_basement_west"), TEXT("screen_basement_east"), TEXT("screen_lounge"), TEXT("screen_reception"), TEXT("screen_courtyard") }) Screens.Add({ Node(TEXT("SetText")), One });
			Layout.Chain(Pin(Parts, TEXT("then_3")), 3.4, 13, Screens);
			for (const FLayout::FStep& Step : Screens) Make.Link(Pin(Words, TEXT("Result")), Pin(Step.Node, TEXT("Text")));
		}
		Layout.Note(TEXT("Each wave: generators 2 to 4 can be started from their wave on, a generator can stop, and at wave 10 the help fails to arrive, but no generator stops. The screens show the number."));

		// A generator stops.
		{
			UEdGraphNode* Any = List(TEXT("Array_IsNotEmpty"), 0.5, 1.4);
			UK2Node_IfThenElse* Some = Branch(Result(Any));
			Layout.Chain(nullptr, 0, 0, { { StopGenerator } });
			Layout.Chain(Need(StopGenerator, FSchema::PN_Then), 1.3, 0, { { Some } });
			UEdGraphNode* Last = List(TEXT("Array_LastIndex"), 0.6, 3);
			UEdGraphNode* Random = Layout.Put(Make.Call(Maths, TEXT("RandomIntegerInRange"), { { TEXT("Min"), TEXT("0") } }), 1.4, 2.8);
			Make.Link(Result(Last), Pin(Random, TEXT("Max")));
			UK2Node_GetArrayItem* Item = Layout.Put(Make.Add<UK2Node_GetArrayItem>(), 2.3, 1.7);
			Make.Link(Get(TEXT("Running"), 1.7, 1.9), Item->GetTargetArrayPin());
			Make.Link(Result(Random), Item->GetIndexPin());
			UEdGraphNode* Choose = Make.Set(TEXT("Failed"));
			Make.Link(Item->GetResultPin(), Pin(Choose, TEXT("Failed"), EGPD_Input));
			UEdGraphNode* Remove = List(TEXT("Array_RemoveItem"), 4, 0);
			Make.Link(Get(TEXT("Failed"), 3.4, 1.1), Pin(Remove, TEXT("Item")));
			UEdGraphNode* Plan = PlanFailure(5.6, 0);
			UEdGraphNode* Parts = Sequence(2);
			Layout.Chain(Some->GetThenPin(), 2.8, 0, { { Choose } });
			Layout.Chain(Need(Choose, FSchema::PN_Then), 4, 0, { { Remove } });
			Layout.Chain(Need(Remove, FSchema::PN_Then), 5.6, 0, { { Plan }, { Parts } });
			UK2Node_SwitchInteger* Which = Switch(Get(TEXT("Failed"), 7, 1.2), 1, 6);
			Layout.Chain(Pin(Parts, TEXT("then_0")), 7.8, 0, { { Which } });
			for (int32 Index = 0; Index < 6; ++Index)
			{
				Layout.Chain(Pin(Which, *FString::FromInt(Index + 1)), 9, Index * 2.1, { { Text(*RestartTexts[Index]), *Generators[Index] }, { Node(TEXT("UnlockButton")), *Generators[Index] }, { Node(TEXT("TurnLightOff")), *Lights[Index] } });
			}
			UEdGraphNode* Tell = NumberedMessage(TEXT("Generator {Number} has stopped."), Get(TEXT("Failed"), 11.6, 1.2), nullptr, 13.4, 0);
			Layout.Chain(Pin(Parts, TEXT("then_1")), 13.4, 0, { { Tell }, { Make.Own(TEXT("UpdateElevator")) } });
		}
		Layout.Note(TEXT("Stops one of the running generators by chance, until a player starts it again, and plans the next time: 2 to 4 waves later. Without generators 1 to 4, the elevator has no power."));

		// The courtyard.
		{
			UK2Node_IfThenElse* Late = Branch(Maths2(TEXT("GreaterEqual_IntInt"), Result(Layout.Put(Node(TEXT("GetCurrentWave")), 0.6, 1.6)), nullptr, TEXT("10"), 1.4, 1.4));
			Layout.Chain(nullptr, 0, 0, { { Make.On(TEXT("courtyard_entered"), TEXT("OnEntered")) }, { Make.Set(TEXT("CourtyardReached"), TEXT("true")) }, { Late } });
			Layout.Chain(Late->GetThenPin(), 3.2, 0, { { Message(TEXT("Help has failed to arrive. Good luck.")) } });
			Layout.Chain(Late->GetElsePin(), 3.2, 1.6, { { Message(TEXT("Help will arrive at wave 10.")) } });
		}
		Layout.Note(TEXT("The first player in the courtyard."));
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
		UEdGraphNode* Horn = With(TEXT("PlaySoundAtMarker"), TEXT("Marker"), TEXT("platform"));
		Need(Horn, FName(TEXT("Sound")))->DefaultValue = TEXT("/Game/S/Horn");
		Make.Chain({ Gone, PrintOf(Of(TEXT("GetPlayerLocation"))), PrintOf(Of(TEXT("IsPlayerAlive"))), With(TEXT("TurnLightOff"), TEXT("Light"), TEXT("Sun")),
			PrintOf(Need(With(TEXT("IsLightOn"), TEXT("Light"), TEXT("Sun")), UEdGraphSchema_K2::PN_ReturnValue)), With(TEXT("TurnLightOn"), TEXT("Light"), TEXT("Sun")), Bell, Horn,
			Make.Call(Own, TEXT("PlaySoundForAll"), { { TEXT("Sound"), TEXT("/Game/S/Horn") } }), Make.Call(Own, TEXT("StopSoundForAll"), { { TEXT("Sound"), TEXT("/Game/S/Horn") } }) });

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
		// A text on the platform too, which each wave changes.
		ABDSMText* Sign = Make.World->SpawnActor<ABDSMText>(FVector(-1575, 1000, 300), FRotator(0, 90, 0));
		Sign->SetActorLabel(TEXT("sign"));
		Sign->Text = TEXT("WAVE 0");
		Sign->Size = 20;
		Sign->Colour = FColor(255, 153, 51);
		Sign->AttachToActor(Platform, FAttachmentTransformRules::KeepWorldTransform);
		UEdGraphNode* Write = With(TEXT("SetText"), TEXT("Sign"), TEXT("sign"));
		Need(Write, FName(TEXT("Text")))->DefaultValue = TEXT("NEW WAVE");
		Make.Chain({ NewWave, PrintOf(Out(NewWave, TEXT("Wave"))), With(TEXT("LockButton"), TEXT("Button"), TEXT("cabin")), Rename, Write, With(TEXT("UnlockButton"), TEXT("Button"), TEXT("cabin")),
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
			Make.Call(UBDSMNodes::StaticClass(), TEXT("PlaySoundForAll"), { { TEXT("Sound"), TEXT("gone.wav") } }), Make.Call(UBDSMNodes::StaticClass(), TEXT("PlaySoundForAll"), { { TEXT("Sound"), TEXT("/Game/S/Gone") } }) });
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

	/** Every node of a Blueprint that works must be allowed in the menu. */
	int32 CheckNodes(const FMaker& Make, const TCHAR* Level)
	{
		int32 Wrong = 0;
		TArray<UEdGraph*> Graphs;
		Make.Blueprint->GetAllGraphs(Graphs);
		for (const UEdGraph* Graph : Graphs) for (const UEdGraphNode* Node : Graph->Nodes)
		{
			// Unreal puts some events into each new Blueprint, which do nothing without a wire.
			if (!Node->IsNodeEnabled()) continue;
			const UK2Node_CallFunction* Call = Cast<UK2Node_CallFunction>(Node);
			const UK2Node_Event* Event = Cast<UK2Node_Event>(Node);
			const UK2Node_ActorBoundEvent* Bound = Cast<UK2Node_ActorBoundEvent>(Node);
			const UK2Node_MacroInstance* Macro = Cast<UK2Node_MacroInstance>(Node);
			if (Call && Call->FunctionReference.IsSelfContext()) continue;
			const UFunction* Function = Call ? Call->GetTargetFunction() : Event ? Event->EventReference.ResolveMember<UFunction>(Make.Blueprint->SkeletonGeneratedClass) : nullptr;
			if (Macro ? FBDSMBlueprint::CanHave(Macro->GetMacroGraph()) : Bound ? FBDSMBlueprint::CanHaveEvent(Bound->DelegatePropertyName) : FBDSMBlueprint::CanHave(Node->GetClass(), Function)) continue;
			++Wrong;
			UE_LOG(LogTests, Error, TEXT("%s: the menu doesn't have the node %s"), Level, *Node->GetNodeTitle(ENodeTitleType::ListView).ToString());
		}
		return Wrong;
	}

	/** What Unreal's menu shows for this Blueprint. */
	void ReadMenu(const FMaker& Make, TSet<FString>& Names, int32& Shown)
	{
		FBlueprintActionFilter Filter;
		Filter.Context.Blueprints.Add(Make.Blueprint);
		Filter.Context.Graphs.Add(Make.Graph);
		Shown = 0;
		for (const auto& Entry : FBlueprintActionDatabase::Get().GetAllActions()) for (const UBlueprintNodeSpawner* Spawner : Entry.Value)
		{
			FBlueprintActionInfo Action(Entry.Key.ResolveObjectPtr(), Spawner);
			if (!Entry.Key.ResolveObjectPtr() || !Spawner || Filter.IsFiltered(Action)) continue;
			++Shown;
			const UK2Node_MacroInstance* Macro = Action.GetNodeClass() == UK2Node_MacroInstance::StaticClass() ? Cast<UK2Node_MacroInstance>(Spawner->GetTemplateNode()) : nullptr;
			const UFunction* Function = Action.GetAssociatedFunction();
			Names.Add(Macro && Macro->GetMacroGraph() ? Macro->GetMacroGraph()->GetName() : Function ? Function->GetName() : Action.GetNodeClass()->GetName());
		}
	}

	int32 CheckMenu(const FMaker& Make)
	{
		int32 Wrong = 0, All, Shown, Other;
		TSet<FString> Before, After, Elsewhere;
		auto& Filters = FModuleManager::GetModuleChecked<FBlueprintGraphModule>(TEXT("BlueprintGraph")).GetExtendedActionMenuFilters();
		auto Ours = MoveTemp(Filters);
		Filters.Reset();
		ReadMenu(Make, Before, All);
		Filters = MoveTemp(Ours);
		ReadMenu(Make, After, Shown);
		UE_LOG(LogTests, Display, TEXT("The menu shows %d of %d nodes"), Shown, All);
		TArray<FString> Sorted = After.Array();
		Sorted.Sort();
		FFileHelper::SaveStringArrayToFile(Sorted, *(FPaths::ProjectSavedDir() / TEXT("Blueprints/Menu.txt")));
		for (const TCHAR* Name : { TEXT("OpenGate"), TEXT("SetText"), TEXT("Delay"), TEXT("K2_SetTimerDelegate"), TEXT("ReceiveBeginPlay"), TEXT("RandomIntegerInRange"), TEXT("Concat_StrStr"), TEXT("K2Node_IfThenElse"), TEXT("K2Node_CustomEvent") })
		{
			if (After.Contains(Name)) continue;
			++Wrong;
			UE_LOG(LogTests, Error, TEXT("The menu should show %s, which Unreal has: %d"), Name, Before.Contains(Name));
		}
		for (const TCHAR* Name : { TEXT("QuitGame"), TEXT("ExecuteConsoleCommand"), TEXT("ReceiveTick"), TEXT("K2Node_SpawnActorFromClass"), TEXT("K2Node_Timeline") })
		{
			if (Before.Contains(Name) && !After.Contains(Name)) continue;
			++Wrong;
			UE_LOG(LogTests, Error, TEXT("The menu should hide %s, which Unreal has: %d"), Name, Before.Contains(Name));
		}
		// What a commandlet doesn't put into the list: macros, and what belongs to this Blueprint and level.
		const auto Check = [&](const UObject* Owner, const UBlueprintNodeSpawner* Spawner, const FString& Name, bool bShow)
		{
			FBlueprintActionFilter Filter;
			Filter.Context.Blueprints.Add(Make.Blueprint);
			Filter.Context.Graphs.Add(Make.Graph);
			FBlueprintActionInfo Action(Owner, Spawner);
			if (Filters.ContainsByPredicate([&](const auto& One) { return One.Execute(Filter, Action); }) != bShow) return;
			++Wrong;
			UE_LOG(LogTests, Error, TEXT("The menu should %s %s"), bShow ? TEXT("show") : TEXT("hide"), *Name);
		};
		const UBlueprint* Macros = LoadObject<UBlueprint>(nullptr, TEXT("/Engine/EditorBlueprintResources/StandardMacros.StandardMacros"));
		for (UEdGraph* Macro : Macros->MacroGraphs)
		{
			const auto SetUp = UBlueprintNodeSpawner::FCustomizeNodeDelegate::CreateLambda([Macro](UEdGraphNode* Node, bool) { CastChecked<UK2Node_MacroInstance>(Node)->SetMacroGraph(Macro); });
			// These need a map or set, or something that only Unreal itself has.
			const bool bShow = !TSet<FString>{ TEXT("ForEachLoopMap"), TEXT("ForEachLoopSet"), TEXT("Can Execute Cosmetic Events"), TEXT("Create and Assign MID"), TEXT("CreateTransaction") }.Contains(Macro->GetName());
			Check(Macros, UBlueprintNodeSpawner::Create(UK2Node_MacroInstance::StaticClass(), nullptr, SetUp), Macro->GetName(), bShow);
		}
		for (TFieldIterator<FMulticastDelegateProperty> It(ABDSMTrigger::StaticClass()); It; ++It)
		{
			const FName Name = It->GetFName();
			Check(It->GetOwnerClass(), UBlueprintBoundEventNodeSpawner::Create(UK2Node_ActorBoundEvent::StaticClass(), *It), Name.ToString(), Name == TEXT("OnEntered") || Name == TEXT("OnLeft"));
		}
		const UClass* Own = Make.Blueprint->SkeletonGeneratedClass;
		int32 Fields = 0;
		for (TFieldIterator<FProperty> It(Own, EFieldIteratorFlags::ExcludeSuper); It; ++It, ++Fields)
		{
			if (Make.Blueprint->NewVariables.ContainsByPredicate([&](const FBPVariableDescription& One) { return One.VarName == It->GetFName(); })) Check(Own, UBlueprintVariableNodeSpawner::CreateFromMemberOrParam(UK2Node_VariableGet::StaticClass(), *It), It->GetName(), true);
		}
		for (TFieldIterator<UFunction> It(Own, EFieldIteratorFlags::ExcludeSuper); It; ++It, ++Fields) Check(Own, UBlueprintFunctionNodeSpawner::Create(*It), It->GetName(), true);
		UE_LOG(LogTests, Display, TEXT("%d macros and %d fields of the Blueprint are checked"), Macros->MacroGraphs.Num(), Fields);
		// Levels that aren't for BDSM keep all nodes.
		ABDSMMapSettings* Settings = CastChecked<ABDSMMapSettings>(Make.Find(TEXT("Settings")));
		ULevel* Level = Settings->GetLevel();
		const int32 At = Level->Actors.IndexOfByKey(Settings);
		Level->Actors[At] = nullptr;
		++GFrameCounter; // it is looked up once in a frame
		ReadMenu(Make, Elsewhere, Other);
		Level->Actors[At] = Settings;
		++GFrameCounter;
		if (Other != All) UE_LOG(LogTests, Error, TEXT("Another level shows %d of %d nodes"), Other, All);
		return Wrong + (Other != All);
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
		if (Level.Value != &Mistakes) Failed += CheckNodes(Make, Level.Key);
		if (Level.Value == &Nodes) Failed += CheckMenu(Make);
		if (Level.Value == &Nodes && !FFileHelper::SaveStringToFile(FBDSMBlueprint(*Blueprint).MakeScript(), *(FPaths::ProjectSavedDir() / TEXT("Blueprints/Nodes.lua")), FFileHelper::EEncodingOptions::ForceUTF8WithoutBOM))
		{
			UE_LOG(LogTests, Error, TEXT("Nodes can't be saved"));
			++Failed;
		}
		const FString Path = bTemplate ? From : FString(TEXT("/Game/Tests/")) + Level.Key;
		UE_LOG(LogTests, Display, TEXT("%s: %d errors, %d warnings, saved: %d"), Level.Key, Results.NumErrors, Results.NumWarnings, UEditorLoadingAndSavingUtils::SaveMap(World, Path));
		const int32 Wanted = Level.Value == &Mistakes ? 17 : 0;
		if (Results.NumErrors != Wanted) UE_LOG(LogTests, Error, TEXT("%s should have %d errors"), Level.Key, Wanted);
		Failed += Results.NumErrors != Wanted;
	}
	GLog->Flush();
	FPlatformMisc::RequestExitWithStatus(true, Failed);
	return Failed;
}

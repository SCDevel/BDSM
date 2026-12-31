#include "BDSMBlueprint.h"

#include "BDSMActors.h"
#include "BDSMAssetList.h"
#include "BDSMBlueprintCheck.h"
#include "BDSMBlueprintFunctions.h"
#include "BDSMMap.h"
#include "BDSMNodes.h"
#include "BDSMSequence.h"
#include "BlueprintCompilationManager.h"
#include "BlueprintTypePromotion.h"
#include "Components/LightComponentBase.h"
#include "EdGraphSchema_K2.h"
#include "Engine/Level.h"
#include "Engine/LevelScriptBlueprint.h"
#include "Interfaces/IPluginManager.h"
#include "K2Node_ActorBoundEvent.h"
#include "K2Node_AssignmentStatement.h"
#include "K2Node_CallFunction.h"
#include "K2Node_CommutativeAssociativeBinaryOperator.h"
#include "K2Node_Composite.h"
#include "K2Node_CreateDelegate.h"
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
#include "K2Node_Literal.h"
#include "K2Node_MacroInstance.h"
#include "K2Node_MakeArray.h"
#include "K2Node_MultiGate.h"
#include "K2Node_PromotableOperator.h"
#include "K2Node_Select.h"
#include "K2Node_SwitchEnum.h"
#include "K2Node_SwitchInteger.h"
#include "K2Node_SwitchName.h"
#include "K2Node_SwitchString.h"
#include "K2Node_TemporaryVariable.h"
#include "K2Node_Timeline.h"
#include "K2Node_VariableGet.h"
#include "K2Node_VariableSet.h"
#include "K2Node_VariableSetRef.h"
#include "K2Node_Self.h"
#include "Kismet/KismetSystemLibrary.h"
#include "Kismet2/BlueprintEditorUtils.h"
#include "Kismet2/CompilerResultsLog.h"
#include "KismetCompiler.h"
#include "LevelSequenceActor.h"
#include "Misc/FileHelper.h"
#include "UObject/TextProperty.h"

namespace
{
	using FSchema = UEdGraphSchema_K2;

	const TCHAR* const NotSupported = TEXT("can't be used in Bodycam");

	/** The same, with what can be used instead. */
	FString Refusal(const UEdGraphNode* Node)
	{
		const UK2Node_Event* Event = Cast<UK2Node_Event>(Node);
		if (Event && Event->GetFunctionName() == TEXT("ReceiveTick")) return TEXT("can't be used in Bodycam. For something that is done again and again, use Set Timer by Event after Event BeginPlay");
		if (Node->IsA<UK2Node_Timeline>()) return TEXT("can't be used in Bodycam. To move something, use Move Object, or a Level Sequence with Play Sequence");
		return NotSupported;
	}

	FString Quoted(const FString& Text)
	{
		FString Safe;
		for (const TCHAR Letter : Text)
		{
			if (Letter == '\n') Safe += TEXT("\\n");
			else if (Letter < 32 || Letter == 127) Safe += FString::Printf(TEXT("\\%03d"), static_cast<int32>(Letter));
			else
			{
				if (Letter == '"' || Letter == '\\') Safe += '\\';
				Safe += Letter;
			}
		}
		return TEXT("\"") + Safe + TEXT("\"");
	}

	FString Quoted(FName Name) { return Quoted(Name.ToString()); }

	FString NumberText(double Value)
	{
		if (!FMath::IsFinite(Value)) return FMath::IsNaN(Value) ? TEXT("(0 / 0)") : Value > 0 ? TEXT("math.huge") : TEXT("-math.huge");
		const FString Text = FString::Printf(TEXT("%.17g"), Value);
		int32 At;
		return Text.FindChar('.', At) || Text.FindChar('e', At) ? Text : Text + TEXT(".0");
	}

	FString VectorText(const FVector& Value) { return FString::Printf(TEXT("B.vector(%s, %s, %s)"), *NumberText(Value.X), *NumberText(Value.Y), *NumberText(Value.Z)); }

	FString RotatorText(const FRotator& Value) { return FString::Printf(TEXT("B.rotator(%s, %s, %s)"), *NumberText(Value.Pitch), *NumberText(Value.Yaw), *NumberText(Value.Roll)); }

	bool IsStruct(const FEdGraphPinType& Type, const UScriptStruct* Struct) { return Type.PinCategory == FSchema::PC_Struct && Type.PinSubCategoryObject == Struct; }

	/** X, Y or Z of a split vector, or Pitch, Yaw or Roll of a split rotator. */
	FString PartOf(const UEdGraphPin* Pin)
	{
		FString Name = Pin->PinName.ToString();
		int32 At;
		return Name.FindLastChar('_', At) ? Name.RightChop(At + 1) : Name;
	}

	FString NameText(const FString& Text) { return Quoted(Text.IsEmpty() ? FString(TEXT("None")) : Text); }

	FString TitleOf(const UEdGraphNode* Node)
	{
		FString Title = Node->GetNodeTitle(ENodeTitleType::ListView).ToString();
		Title.ReplaceCharInline('\n', ' ');
		return Title.Replace(TEXT("\r"), TEXT(""));
	}

	bool IsExec(const UEdGraphPin* Pin) { return Pin->PinType.PinCategory == FSchema::PC_Exec; }

	bool IsPure(const UEdGraphNode* Node)
	{
		const UK2Node* Own = Cast<UK2Node>(Node);
		return Own && Own->IsNodePure();
	}

	/** The graph inside of a macro or collapsed node, or nullptr for others. */
	const UEdGraph* GraphIn(const UEdGraphNode* Node)
	{
		if (const UK2Node_MacroInstance* Macro = Cast<UK2Node_MacroInstance>(Node)) return Macro->GetMacroGraph();
		const UK2Node_Composite* Composite = Cast<UK2Node_Composite>(Node);
		return Composite ? Composite->BoundGraph.Get() : nullptr;
	}

	/** Where the wires come into such a graph, or leave it. */
	const UK2Node_Tunnel* TunnelIn(const UEdGraph* Graph, bool bEntry)
	{
		for (const UEdGraphNode* Node : Graph->Nodes)
		{
			const UK2Node_Tunnel* Tunnel = Cast<UK2Node_Tunnel>(Node);
			if (Tunnel && !GraphIn(Tunnel) && !Tunnel->IsA<UK2Node_MacroInstance>() && (bEntry ? Tunnel->bCanHaveOutputs : Tunnel->bCanHaveInputs)) return Tunnel;
		}
		return nullptr;
	}

	bool IsTunnel(const UEdGraphNode* Node) { return Node->GetClass() == UK2Node_Tunnel::StaticClass(); }

	bool IsLocal(const UK2Node_Variable* Node) { return Node->VariableReference.IsLocalScope(); }

	FString Joined(const TArray<FString>& Parts) { return FString::Join(Parts, TEXT(", ")); }

	/** The Lua of a node of BDSM or of one of Unreal's own functions, or nothing if scripts can't have it. */
	FString LuaOf(const UFunction* Function)
	{
		const UClass* Owner = Function ? Function->GetOwnerClass() : nullptr;
		if (Owner == UBDSMNodes::StaticClass()) return Function->GetMetaData(TEXT("BDSMLua"));
		const FString* Known = Owner && Owner->GetOutermost()->GetName() == TEXT("/Script/Engine") ? GetBDSMFunctions().Find(Function->GetFName()) : nullptr;
		return Known ? *Known : FString();
	}

	/** Those that are written in another way than by the table: see Statement and Timer. */
	bool IsTimed(const UFunction* Function)
	{
		static const TSet<FName> Names = { TEXT("Delay"), TEXT("RetriggerableDelay"), TEXT("DelayUntilNextTick"), TEXT("K2_SetTimer"), TEXT("K2_SetTimerDelegate"), TEXT("K2_SetTimerForNextTick"),
			TEXT("K2_SetTimerForNextTickDelegate"), TEXT("K2_ClearTimer"), TEXT("K2_ClearTimerDelegate") };
		return Function && Function->GetOwnerClass() == UKismetSystemLibrary::StaticClass() && Names.Contains(Function->GetFName());
	}
}

// Which nodes can be used -----------------------------------------------------

bool FBDSMBlueprint::CanCall(const UFunction* Function) { return IsTimed(Function) || !LuaOf(Function).IsEmpty(); }

bool FBDSMBlueprint::CanHave(const UClass* Kind, const UFunction* Function)
{
	if (Kind->IsChildOf<UK2Node_PromotableOperator>())
	{
		// One node for all types: it finds its function when it gets its wires.
		TArray<UFunction*> All;
		FTypePromotion::GetAllFuncsForOp(FTypePromotion::GetOpNameFromFunction(Function), All);
		return All.ContainsByPredicate(&CanCall);
	}
	if (Kind->IsChildOf<UK2Node_CallFunction>()) return CanCall(Function);
	if (Kind->IsChildOf<UK2Node_CustomEvent>()) return true;
	if (Kind->IsChildOf<UK2Node_Event>()) return Kind == UK2Node_Event::StaticClass() && Function && Function->GetFName() == TEXT("ReceiveBeginPlay");
	// Statement and Output write these.
	for (const UClass* One : { UK2Node_IfThenElse::StaticClass(), UK2Node_MultiGate::StaticClass(), UK2Node_SwitchInteger::StaticClass(), UK2Node_SwitchString::StaticClass(), UK2Node_SwitchName::StaticClass(),
		UK2Node_SwitchEnum::StaticClass(), UK2Node_Variable::StaticClass(), UK2Node_VariableSetRef::StaticClass(), UK2Node_AssignmentStatement::StaticClass(), UK2Node_TemporaryVariable::StaticClass(),
		UK2Node_FormatText::StaticClass(), UK2Node_GetArrayItem::StaticClass(), UK2Node_MakeArray::StaticClass(), UK2Node_EnumEquality::StaticClass(), UK2Node_Select::StaticClass(), UK2Node_CreateDelegate::StaticClass(),
		UK2Node_Self::StaticClass(), UK2Node_Literal::StaticClass(), UK2Node_Knot::StaticClass(), UK2Node_Composite::StaticClass(), UK2Node_FunctionEntry::StaticClass(), UK2Node_FunctionResult::StaticClass() })
	{
		if (Kind->IsChildOf(One)) return true;
	}
	// Comments and other things that aren't Blueprint nodes stay.
	return Kind == UK2Node_ExecutionSequence::StaticClass() || Kind == UK2Node_Tunnel::StaticClass() || !Kind->IsChildOf<UK2Node>();
}

bool FBDSMBlueprint::CanHave(const UEdGraph* Macro)
{
	if (!Macro) return false;
	for (const UEdGraphNode* Node : Macro->Nodes)
	{
		if (!Node) continue;
		const UK2Node_CallFunction* Call = Cast<UK2Node_CallFunction>(Node);
		const UK2Node_MacroInstance* Inner = Cast<UK2Node_MacroInstance>(Node);
		if (Inner ? !CanHave(Inner->GetMacroGraph()) : !CanHave(Node->GetClass(), Call ? Call->GetTargetFunction() : nullptr)) return false;
	}
	return true;
}

bool FBDSMBlueprint::CanHaveEvent(FName Name)
{
	return Name == GET_MEMBER_NAME_CHECKED(ABDSMTrigger, OnEntered) || Name == GET_MEMBER_NAME_CHECKED(ABDSMTrigger, OnLeft) || Name == GET_MEMBER_NAME_CHECKED(ABDSMButton, OnUsed)
		|| Name == GET_MEMBER_NAME_CHECKED(ABDSMMapSettings, OnPlayerJoined) || Name == GET_MEMBER_NAME_CHECKED(ABDSMMapSettings, OnPlayerLeft) || Name == GET_MEMBER_NAME_CHECKED(ABDSMMapSettings, OnWaveStarted);
}

bool FBDSMBlueprint::IsForGame(const UBlueprint* Blueprint)
{
	const ULevelScriptBlueprint* Own = Cast<ULevelScriptBlueprint>(Blueprint);
	const ULevel* Level = Own ? Own->GetLevel() : nullptr;
	return Level && Level->Actors.ContainsByPredicate([](const AActor* Actor) { return Actor && Actor->IsA<ABDSMMapSettings>(); });
}

FBDSMBlueprint::FBDSMBlueprint(const UBlueprint& InBlueprint) : Blueprint(InBlueprint)
{
	AddVariables();
	for (const UEdGraph* Graph : Blueprint.UbergraphPages) AddEvents(Graph, nullptr);
	for (int32 Index = 0; Index < Waiting.Num(); ++Index)
	{
		const FPlacedNode Next = Waiting[Index];
		AddNode(Next);
	}
}

void FBDSMBlueprint::Fail(const UEdGraphNode* Node, const FScope* Scope, const FString& Text)
{
	// Inside of Unreal's own macros nobody can change anything, so it is reported where the macro is used.
	for (; Scope && Scope->Instance; Scope = Scope->Parent)
	{
		if (!Node->IsIn(&Blueprint)) Node = Scope->Instance;
	}
	const bool bKnown = Problems.ContainsByPredicate([&](const FBDSMNodeProblem& One) { return One.Node == Node && One.Text == Text; });
	if (!bKnown) Problems.Add({ Text, Node });
}

const FBDSMBlueprint::FScope* FBDSMBlueprint::Inside(const UEdGraphNode* Instance, const FScope* Parent, bool bFunction)
{
	for (const TUniquePtr<FScope>& Scope : Scopes) if (Scope->Instance == Instance && Scope->Parent == Parent) return Scope.Get();
	FScope* Scope = Scopes.Add_GetRef(MakeUnique<FScope>()).Get();
	Scope->Parent = Parent;
	Scope->Instance = Instance;
	Scope->bFunction = bFunction || (Parent && Parent->bFunction);
	return Scope;
}

// Variables and types ---------------------------------------------------------

bool FBDSMBlueprint::IsKnown(const FEdGraphPinType& Type)
{
	if (Type.ContainerType != EPinContainerType::None && Type.ContainerType != EPinContainerType::Array) return false;
	const FName Kind = Type.PinCategory;
	return Kind == FSchema::PC_Boolean || Kind == FSchema::PC_Int || Kind == FSchema::PC_Int64 || Kind == FSchema::PC_Byte || Kind == FSchema::PC_Real
		|| Kind == FSchema::PC_String || Kind == FSchema::PC_Name || Kind == FSchema::PC_Text
		|| IsStruct(Type, TBaseStructure<FVector>::Get()) || IsStruct(Type, TBaseStructure<FRotator>::Get()) || IsStruct(Type, FTimerHandle::StaticStruct())
		|| (Kind == FSchema::PC_Object && Type.PinSubCategoryObject == UBDSMPlayer::StaticClass());
}

FString FBDSMBlueprint::Default(const FEdGraphPinType& Type)
{
	FString Lua;
	if (Type.IsArray()) return TEXT("{}");
	return Constant(Type, FString(), Lua) ? Lua : FString(TEXT("nil"));
}

bool FBDSMBlueprint::Constant(const FEdGraphPinType& Type, const FString& Text, FString& Lua)
{
	if (!IsKnown(Type) || Type.IsContainer()) return false;
	const FName Kind = Type.PinCategory;
	if (Kind == FSchema::PC_Boolean) Lua = Text.ToBool() ? TEXT("true") : TEXT("false");
	else if (Kind == FSchema::PC_Int) Lua = FString::FromInt(FCString::Atoi(*Text));
	else if (Kind == FSchema::PC_Int64) Lua = FString::Printf(TEXT("%lld"), FCString::Atoi64(*Text));
	else if (Kind == FSchema::PC_Byte)
	{
		const UEnum* Enum = Cast<UEnum>(Type.PinSubCategoryObject.Get());
		Lua = FString::FromInt(Enum && !Text.IsEmpty() ? static_cast<int32>(Enum->GetValueByNameString(Text)) : FCString::Atoi(*Text));
	}
	else if (Kind == FSchema::PC_Real) Lua = NumberText(FCString::Atod(*Text));
	else if (Kind == FSchema::PC_Name) Lua = NameText(Text);
	else if (Kind == FSchema::PC_Object) Lua = TEXT("false"); // nobody
	else if (IsStruct(Type, FTimerHandle::StaticStruct())) Lua = TEXT("false"); // no timer
	else if (IsStruct(Type, TBaseStructure<FRotator>::Get()))
	{
		// Unreal writes both P=0 and Pitch=0, or only the numbers in this order.
		FRotator Value = FRotator::ZeroRotator;
		TArray<FString> Parts;
		if (Text.Contains(TEXT("Pitch=")))
		{
			FParse::Value(*Text, TEXT("Pitch="), Value.Pitch);
			FParse::Value(*Text, TEXT("Yaw="), Value.Yaw);
			FParse::Value(*Text, TEXT("Roll="), Value.Roll);
		}
		else if (Text.Contains(TEXT("="))) Value.InitFromString(Text);
		else if (Text.ParseIntoArray(Parts, TEXT(",")) == 3) Value = FRotator(FCString::Atod(*Parts[0]), FCString::Atod(*Parts[1]), FCString::Atod(*Parts[2]));
		Lua = RotatorText(Value);
	}
	else if (Kind == FSchema::PC_Struct)
	{
		FVector Value = FVector::ZeroVector;
		if (Text.Contains(TEXT("="))) Value.InitFromString(Text);
		else
		{
			TArray<FString> Parts;
			Text.ParseIntoArray(Parts, TEXT(","));
			for (int32 Axis = 0; Axis < FMath::Min(3, Parts.Num()); ++Axis) Value[Axis] = FCString::Atod(*Parts[Axis]);
		}
		Lua = VectorText(Value);
	}
	else Lua = Quoted(Text);
	return true;
}

FString FBDSMBlueprint::ToLua(const FProperty* Property, const void* Value)
{
	if (const FBoolProperty* Boolean = CastField<FBoolProperty>(Property)) return Boolean->GetPropertyValue(Value) ? TEXT("true") : TEXT("false");
	if (const FNumericProperty* Number = CastField<FNumericProperty>(Property))
	{
		return Number->IsFloatingPoint() ? NumberText(Number->GetFloatingPointPropertyValue(Value)) : FString::Printf(TEXT("%lld"), Number->GetSignedIntPropertyValue(Value));
	}
	if (const FEnumProperty* Enum = CastField<FEnumProperty>(Property)) return FString::Printf(TEXT("%lld"), Enum->GetUnderlyingProperty()->GetSignedIntPropertyValue(Value));
	if (const FStrProperty* String = CastField<FStrProperty>(Property)) return Quoted(String->GetPropertyValue(Value));
	if (const FNameProperty* Name = CastField<FNameProperty>(Property)) return NameText(Name->GetPropertyValue(Value).ToString());
	if (const FTextProperty* Text = CastField<FTextProperty>(Property)) return Quoted(Text->GetPropertyValue(Value).ToString());
	if (const FStructProperty* Struct = CastField<FStructProperty>(Property); Struct && Struct->Struct == TBaseStructure<FVector>::Get())
	{
		return VectorText(*static_cast<const FVector*>(Value));
	}
	if (const FStructProperty* Struct = CastField<FStructProperty>(Property); Struct && Struct->Struct == TBaseStructure<FRotator>::Get())
	{
		return RotatorText(*static_cast<const FRotator*>(Value));
	}
	if (const FStructProperty* Struct = CastField<FStructProperty>(Property); Struct && Struct->Struct == FTimerHandle::StaticStruct()) return TEXT("false");
	if (const FObjectProperty* Object = CastField<FObjectProperty>(Property); Object && Object->PropertyClass == UBDSMPlayer::StaticClass()) return TEXT("false");
	if (const FArrayProperty* Array = CastField<FArrayProperty>(Property))
	{
		FScriptArrayHelper Items(Array, Value);
		TArray<FString> Parts;
		for (int32 Index = 0; Index < Items.Num(); ++Index) Parts.Add(ToLua(Array->Inner, Items.GetRawPtr(Index)));
		return Parts.Contains(FString()) ? FString() : TEXT("{ ") + Joined(Parts) + TEXT(" }");
	}
	return {};
}

FEdGraphPinType FBDSMBlueprint::TypeOf(const UEdGraphPin* Pin, const FScope* Scope) const
{
	FEdGraphPinType Type = Pin->PinType;
	// The nodes in a macro for all types only know theirs where the macro is used.
	for (; Type.PinCategory == FSchema::PC_Wildcard && Scope && Scope->Instance; Scope = Scope->Parent)
	{
		const UK2Node_MacroInstance* Macro = Cast<UK2Node_MacroInstance>(Scope->Instance);
		if (!Macro) continue;
		// Its pins have the types that are used there. ResolvedWildcardType can be empty.
		FEdGraphPinType Found;
		const UEdGraph* Graph = Macro->GetMacroGraph();
		for (const UEdGraphNode* Tunnel : Graph ? Graph->Nodes : TArray<TObjectPtr<UEdGraphNode>>())
		{
			if (Tunnel->GetClass() != UK2Node_Tunnel::StaticClass()) continue;
			for (const UEdGraphPin* Inside : Tunnel->Pins)
			{
				if (Inside->PinType.PinCategory != FSchema::PC_Wildcard) continue;
				const UEdGraphPin* Outside = Macro->FindPin(Inside->PinName, UEdGraphPin::GetComplementaryDirection(Inside->Direction));
				if (!Outside || Outside->PinType.PinCategory == FSchema::PC_Wildcard) continue;
				const FEdGraphPinType& Now = Outside->PinType;
				if (!Found.PinCategory.IsNone() && (Found.PinCategory != Now.PinCategory || Found.PinSubCategoryObject != Now.PinSubCategoryObject)) return {};
				Found = Now;
			}
		}
		// Not known yet: it may be a macro in another one.
		if (Found.PinCategory.IsNone()) continue;
		Found.ContainerType = Type.ContainerType;
		Type = Found;
	}
	return Type;
}

void FBDSMBlueprint::AddVariables()
{
	const UClass* Class = Blueprint.GeneratedClass;
	const UObject* Defaults = Class ? Class->GetDefaultObject(false) : nullptr;
	for (const FBPVariableDescription& Variable : Blueprint.NewVariables)
	{
		// One of another type only matters if a node uses it, and is reported there.
		if (!IsKnown(Variable.VarType)) continue;
		const FProperty* Property = Defaults ? FindFProperty<FProperty>(Class, Variable.VarName) : nullptr;
		FString Lua = Property ? ToLua(Property, Property->ContainerPtrToValuePtr<void>(Defaults)) : FString();
		if (Lua.IsEmpty() && !Constant(Variable.VarType, Variable.DefaultValue, Lua)) Lua = Default(Variable.VarType);
		VariableNames.Add(Variable.VarName);
		Variables.Add(FString::Printf(TEXT("[%s] = %s"), *Quoted(Variable.VarName), *Lua));
	}
}

// Wires -----------------------------------------------------------------------

int32 FBDSMBlueprint::NumberOf(const UEdGraphNode* Node, const FScope* Scope)
{
	const FPlacedNode Placed(Node, Scope);
	const int32* Known = Numbers.Find(Placed);
	return Known ? *Known : Numbers.Add(Placed, Numbers.Num() + 1);
}

int32 FBDSMBlueprint::Use(const UEdGraphNode* Node, const FScope* Scope)
{
	const FPlacedNode Placed(Node, Scope);
	bool bKnown;
	Used.Add(Placed, &bKnown);
	if (!bKnown) Waiting.Add(Placed);
	return NumberOf(Node, Scope);
}

FBDSMBlueprint::FPlacedPin FBDSMBlueprint::Follow(const UEdGraphPin* Pin, const FScope* Scope)
{
	// An output only starts a white wire. Values are followed from the input back to where they come from.
	const EEdGraphPinDirection Side = Pin->Direction;
	FString Part;
	for (int32 Left = 1000; Left > 0; --Left)
	{
		if (Pin->LinkedTo.IsEmpty()) return Side == EGPD_Output ? FPlacedPin() : FPlacedPin{ Pin, Scope, Part };
		const UEdGraphPin* Other = Pin->LinkedTo[0];
		const UEdGraphNode* Node = Other->GetOwningNode();
		if (Other->ParentPin)
		{
			Part = PartOf(Other);
			Other = Other->ParentPin;
		}
		const UEdGraphPin* Next = nullptr;
		const FScope* NextScope = Scope;
		if (const UK2Node_Knot* Knot = Cast<UK2Node_Knot>(Node)) Next = Side == EGPD_Output ? Knot->GetOutputPin() : Knot->GetInputPin();
		else if (const UEdGraph* Graph = GraphIn(Node))
		{
			const UK2Node_Tunnel* Tunnel = TunnelIn(Graph, Side == EGPD_Output);
			Next = Tunnel ? Tunnel->FindPin(Other->PinName, Side) : nullptr;
			NextScope = Inside(Node, Scope);
			if (!Next) Fail(Node, Scope, NotSupported);
		}
		else if (IsTunnel(Node) && Scope && Scope->Instance)
		{
			Next = Scope->Instance->FindPin(Other->PinName, Side);
			NextScope = Scope->Parent;
		}
		else return { Other, Scope, Part };
		if (!Next) return {};
		Pin = Next;
		Scope = NextScope;
		// The other end can be split as well.
		if (!Part.IsEmpty() && !Pin->SubPins.IsEmpty())
		{
			for (const UEdGraphPin* Sub : Pin->SubPins) if (PartOf(Sub) == Part) Pin = Sub;
			Part.Empty();
		}
	}
	return {};
}

FString FBDSMBlueprint::Go(const UEdGraphPin* Pin, const FScope* Scope)
{
	const FPlacedPin Next = Pin ? Follow(Pin, Scope) : FPlacedPin();
	if (!Next.Pin) return FString();
	const UK2Node_MultiGate* Gate = Cast<UK2Node_MultiGate>(Next.Pin->GetOwningNode());
	if (Gate && Next.Pin->PinName == TEXT("Reset")) return FString::Printf(TEXT("B.reset_gate(%s, %d)"), Next.Scope && Next.Scope->bFunction ? TEXT("L") : TEXT("V"), NumberOf(Gate, Next.Scope));
	return FString::Printf(TEXT("N[%d]()"), Use(Next.Pin->GetOwningNode(), Next.Scope));
}

// Nodes with a white wire -----------------------------------------------------

void FBDSMBlueprint::AddEvents(const UEdGraph* Graph, const FScope* Scope)
{
	for (const UEdGraphNode* Node : Graph->Nodes)
	{
		if (!Node || !Node->IsNodeEnabled()) continue;
		if (Node->IsA<UK2Node_Event>()) AddEvent(Node, Scope);
		else if (const UK2Node_Composite* Composite = Cast<UK2Node_Composite>(Node); Composite && Composite->BoundGraph) AddEvents(Composite->BoundGraph, Inside(Node, Scope));
	}
}

void FBDSMBlueprint::AddEvent(const UEdGraphNode* Node, const FScope* Scope)
{
	const UEdGraphPin* Then = Node->FindPin(FSchema::PN_Then);
	// Own events only start when another node calls them.
	if (!Then || Then->LinkedTo.IsEmpty() || Node->IsA<UK2Node_CustomEvent>()) return;
	const FPlacedPin First = Follow(Then, Scope);
	if (!First.Pin) return;
	if (const UK2Node_ActorBoundEvent* Bound = Cast<UK2Node_ActorBoundEvent>(Node))
	{
		const AActor* Actor = Bound->GetReferencedLevelActor();
		if (!Actor) return Fail(Node, Scope, TEXT("belongs to an actor that the level doesn't have any more"));
		const int32 Next = Use(First.Pin->GetOwningNode(), First.Scope), Own = NumberOf(Node, Scope);
		const FName Name = Bound->DelegatePropertyName;
		const bool bJoined = Name == GET_MEMBER_NAME_CHECKED(ABDSMMapSettings, OnPlayerJoined);
		const bool bLeft = Name == GET_MEMBER_NAME_CHECKED(ABDSMTrigger, OnLeft);
		if (bLeft || Name == GET_MEMBER_NAME_CHECKED(ABDSMTrigger, OnEntered) || Name == GET_MEMBER_NAME_CHECKED(ABDSMButton, OnUsed))
		{
			Events.Add(FString::Printf(TEXT("    map:on_event(%s, function(event) B.used(event, N[%d], %d) end) -- %s"), *Quoted(Actor->GetActorLabel() + (bLeft ? TEXT(".left") : TEXT(""))), Next, Own, *TitleOf(Node)));
		}
		else if (bJoined || Name == GET_MEMBER_NAME_CHECKED(ABDSMMapSettings, OnPlayerLeft))
		{
			Events.Add(FString::Printf(TEXT("    B.on_players(%s, N[%d], %d) -- %s"), bJoined ? TEXT("\"joined\"") : TEXT("\"left\""), Next, Own, *TitleOf(Node)));
		}
		else if (Name == GET_MEMBER_NAME_CHECKED(ABDSMMapSettings, OnWaveStarted))
		{
			Events.Add(FString::Printf(TEXT("    map:on_event(\"bdsm.wave\", function(event) B.wave(event, N[%d], %d) end) -- %s"), Next, Own, *TitleOf(Node)));
		}
		else Fail(Node, Scope, NotSupported);
		return;
	}
	const UK2Node_Event* Event = CastChecked<UK2Node_Event>(Node);
	if (Event->GetClass() != UK2Node_Event::StaticClass() || Event->GetFunctionName() != TEXT("ReceiveBeginPlay")) return Fail(Node, Scope, Refusal(Node));
	Start = Use(First.Pin->GetOwningNode(), First.Scope);
}

void FBDSMBlueprint::AddNode(const FPlacedNode& Placed)
{
	const UEdGraphNode* Node = Placed.Key;
	const FScope* Scope = Placed.Value;
	FBody Body;
	FString Last;
	if (!Node->IsNodeEnabled()) Fail(Node, Scope, TEXT("is disabled; delete it or enable it"));
	else Last = Statement(Node, Scope, Body);
	FString Text = FString::Printf(TEXT("N[%d] = function() -- %s\n    B.step()\n"), NumberOf(Node, Scope), *TitleOf(Node));
	for (const FString& Line : Body.Lines) Text += TEXT("    ") + Line + TEXT("\n");
	if (!Last.IsEmpty() && Last != TEXT("return ")) Text += TEXT("    ") + Last + TEXT("\n");
	Functions.Add(Text + TEXT("end\n"));
}

FString FBDSMBlueprint::Statement(const UEdGraphNode* Node, const FScope* Scope, FBody& Body)
{
	const FString Next = TEXT("return ") + Go(Node->FindPin(FSchema::PN_Then, EGPD_Output), Scope);
	const TCHAR* Store = Scope && Scope->bFunction ? TEXT("L") : TEXT("V");
	if (Node->IsA<UK2Node_FunctionEntry>())
	{
		AddFunction(Node, Scope, Body);
		return Next;
	}
	if (Node->IsA<UK2Node_FunctionResult>())
	{
		for (const UEdGraphPin* Pin : Node->Pins)
		{
			if (Pin->Direction == EGPD_Input && !IsExec(Pin) && !Pin->ParentPin) Body.Lines.Add(FString::Printf(TEXT("L[%s] = %s"), *Quoted(Pin->PinName), *Copied(Pin, Scope, Body)));
		}
		return TEXT("L[0] = true"); // nothing of this function runs after it
	}
	if (const UK2Node_IfThenElse* Branch = Cast<UK2Node_IfThenElse>(Node))
	{
		const FString Condition = Value(Branch->GetConditionPin(), Scope, Body);
		return FString::Printf(TEXT("if %s then return %s else return %s end"), *Condition, *Go(Branch->GetThenPin(), Scope), *Go(Branch->GetElsePin(), Scope));
	}
	// Not those that are made from it, such as Multi Gate.
	if (Node->GetClass() == UK2Node_ExecutionSequence::StaticClass())
	{
		TArray<FString> Parts;
		for (const UEdGraphPin* Pin : Node->Pins)
		{
			const FString One = Pin->Direction == EGPD_Output ? Go(Pin, Scope) : FString();
			if (!One.IsEmpty()) Parts.Add(One);
		}
		if (Parts.IsEmpty()) return {};
		// The last one ends this function, so that loops don't pile up.
		const FString Final = Parts.Pop();
		for (const FString& One : Parts) Body.Lines.Add(One + (Scope && Scope->bFunction ? TEXT(" if L[0] then return end") : TEXT("")));
		return TEXT("return ") + Final;
	}
	if (const UK2Node_MultiGate* Gate = Cast<UK2Node_MultiGate>(Node))
	{
		const TArray<UEdGraphPin*> Outs = Node->Pins.FilterByPredicate([](const UEdGraphPin* Pin) { return Pin->Direction == EGPD_Output; });
		Body.Lines.Add(FString::Printf(TEXT("local out = B.multi_gate(%s, %d, %d, %s, %s, %s)"), Store, NumberOf(Node, Scope), Outs.Num(), *Value(Gate->FindPin(TEXT("IsRandom")), Scope, Body),
			*Value(Gate->FindPin(TEXT("Loop")), Scope, Body), *Value(Gate->FindPin(TEXT("StartIndex")), Scope, Body)));
		for (int32 Index = 0; Index < Outs.Num(); ++Index) Body.Lines.Add(FString::Printf(TEXT("if out == %d then return %s end"), Index, *Go(Outs[Index], Scope)));
		return {};
	}
	if (const UK2Node_Switch* Switch = Cast<UK2Node_Switch>(Node))
	{
		const UK2Node_SwitchEnum* Enum = Cast<UK2Node_SwitchEnum>(Node);
		const bool bNumber = Node->IsA<UK2Node_SwitchInteger>() || (Enum && Enum->Enum), bName = Node->IsA<UK2Node_SwitchName>();
		const UK2Node_SwitchString* String = Cast<UK2Node_SwitchString>(Node);
		if (!bNumber && !bName && !String)
		{
			Fail(Node, Scope, NotSupported);
			return {};
		}
		const bool bExact = bNumber || (String && String->bIsCaseSensitive);
		Body.Lines.Add(TEXT("local case = ") + Value(Switch->GetSelectionPin(), Scope, Body));
		for (const UEdGraphPin* Pin : Node->Pins)
		{
			if (Pin->Direction != EGPD_Output || !IsExec(Pin) || Pin == Switch->GetDefaultPin()) continue;
			const FString Case = Enum ? FString::Printf(TEXT("%lld"), Enum->Enum->GetValueByNameString(Pin->PinName.ToString())) : bNumber ? Pin->PinName.ToString() : Quoted(Pin->PinName);
			const FString Test = bExact ? TEXT("case == ") + Case : TEXT("B.same_text(case, ") + Case + TEXT(")");
			Body.Lines.Add(FString::Printf(TEXT("if %s then return %s end"), *Test, *Go(Pin, Scope)));
		}
		return Switch->GetDefaultPin() ? TEXT("return ") + Go(Switch->GetDefaultPin(), Scope) : FString();
	}
	if (const UK2Node_VariableSet* Set = Cast<UK2Node_VariableSet>(Node))
	{
		const FName Name = Set->GetVarName();
		if (!IsLocal(Set) && (!Set->VariableReference.IsSelfContext() || !VariableNames.Contains(Name))) Fail(Node, Scope, NotSupported);
		else Body.Lines.Add(FString::Printf(TEXT("%s[%s] = %s"), IsLocal(Set) ? TEXT("L") : TEXT("V"), *Quoted(Name), *Copied(Set->FindPin(Name, EGPD_Input), Scope, Body)));
		return Next;
	}
	const UK2Node_AssignmentStatement* Assign = Cast<UK2Node_AssignmentStatement>(Node);
	const UK2Node_VariableSetRef* Reference = Cast<UK2Node_VariableSetRef>(Node);
	if (Assign || Reference)
	{
		const FString Where = Target(Assign ? Assign->GetVariablePin() : Reference->GetTargetPin(), Scope);
		if (Where.IsEmpty()) Fail(Node, Scope, NotSupported);
		else Body.Lines.Add(Where + TEXT(" = ") + Copied(Assign ? Assign->GetValuePin() : Reference->GetValuePin(), Scope, Body));
		return Next;
	}
	if (const UK2Node_CallFunction* Function = Cast<UK2Node_CallFunction>(Node); Function && !IsPure(Node))
	{
		const FName Name = Function->GetFunctionName();
		const bool bAgain = Name == TEXT("RetriggerableDelay"), bTick = Name == TEXT("DelayUntilNextTick");
		if (Name == TEXT("Delay") || bAgain || bTick)
		{
			const FString Seconds = bTick ? FString(TEXT("0")) : Value(Node->FindPin(TEXT("Duration")), Scope, Body);
			Body.Lines.Add(FString::Printf(TEXT("B.delay(%d, %s, function() %s end, %s)"), NumberOf(Node, Scope), *Seconds, *Next, bAgain ? TEXT("true") : TEXT("false")));
			return {};
		}
		bool bMany = false;
		const FString Text = Call(Function, Scope, Body, bMany);
		const UFunction* Known = Function->GetTargetFunction();
		if (Known && Known->GetOwnerClass() == UBDSMNodes::StaticClass() && Known->HasMetaData(FBlueprintMetadata::MD_Latent))
		{
			Body.Lines.Add(Text);
			return {}; // it goes on by itself
		}
		const bool bNeeded = Node->Pins.ContainsByPredicate([](const UEdGraphPin* Pin)
		{
			return Pin->Direction == EGPD_Output && !IsExec(Pin) && (!Pin->LinkedTo.IsEmpty() || Pin->SubPins.ContainsByPredicate([](const UEdGraphPin* Sub) { return !Sub->LinkedTo.IsEmpty(); }));
		});
		Body.Lines.Add(bNeeded ? FString::Printf(TEXT("%s[%d] = %s"), Store, NumberOf(Node, Scope), *Text) : Text);
		return Next;
	}
	Fail(Node, Scope, Refusal(Node));
	return {};
}

void FBDSMBlueprint::AddFunction(const UEdGraphNode* Node, const FScope* Scope, FBody& Body)
{
	for (const FBPVariableDescription& Variable : CastChecked<UK2Node_FunctionEntry>(Node)->LocalVariables)
	{
		FString Lua;
		if (!IsKnown(Variable.VarType)) continue;
		if (!Constant(Variable.VarType, Variable.DefaultValue, Lua))
		{
			Lua = Default(Variable.VarType);
			if (!Variable.DefaultValue.IsEmpty() && Variable.DefaultValue != TEXT("()")) Fail(Node, Scope, FString::Printf(TEXT("has the variable %s, whose list must be empty at first"), *Variable.VarName.ToString()));
		}
		Body.Lines.Add(FString::Printf(TEXT("L[%s] = %s"), *Quoted(Variable.VarName), *Lua));
	}
	for (const UEdGraphPin* Pin : Node->Pins)
	{
		if (Pin->Direction == EGPD_Output && Pin->PinType.bIsReference && !Pin->PinType.bIsConst) Fail(Node, Scope, TEXT("has an input by reference, which can't be used in Bodycam"));
	}
}

// Functions -------------------------------------------------------------------

FString FBDSMBlueprint::Fill(FString Text, TFunctionRef<FString(const FString&)> Get) const
{
	FString Done;
	for (int32 From; Text.FindChar('{', From); )
	{
		// A { that is Lua's own has no name after it.
		const bool bName = From + 1 < Text.Len() && (FChar::IsAlpha(Text[From + 1]) || Text[From + 1] == '@');
		int32 To = From;
		while (bName && To < Text.Len() && Text[To] != '}') ++To;
		if (!bName)
		{
			Done += Text.Left(From + 1);
			Text.RightChopInline(From + 1);
			continue;
		}
		FString New = Get(Text.Mid(From + 1, To - From - 1));
		// Lua needs this for "text":upper().
		if (To + 1 < Text.Len() && Text[To + 1] == ':') New = TEXT("(") + New + TEXT(")");
		Done += Text.Left(From) + New;
		Text.RightChopInline(To + 1);
	}
	return Done + Text;
}

FString FBDSMBlueprint::Call(const UK2Node_CallFunction* Node, const FScope* Scope, FBody& Body, bool& bMany)
{
	const UFunction* Function = Node->GetTargetFunction();
	const UClass* Owner = Function ? Function->GetOwnerClass() : nullptr;
	if (Node->FunctionReference.IsSelfContext()) return OwnFunction(Node, Scope, Body, bMany);
	if (const FString Known = Timer(Node, Scope, Body); !Known.IsEmpty()) return Known;
	const bool bOwn = Owner == UBDSMNodes::StaticClass();
	FString Text = LuaOf(Function);
	if (Text.IsEmpty())
	{
		Fail(Node, Scope, NotSupported);
		return TEXT("nil");
	}
	bMany = Text.RemoveFromStart(TEXT("="));
	const auto Get = [&](const FString& Name)
	{
		if (Name == TEXT("@then"))
		{
			const FString Next = Go(Node->FindPin(FSchema::PN_Then, EGPD_Output), Scope);
			return Next.IsEmpty() ? FString(TEXT("nil")) : FString::Printf(TEXT("function() return %s end"), *Next);
		}
		if (Name == TEXT("@seconds"))
		{
			const FPlacedPin Source = Follow(Node->FindPin(TEXT("Sequence")), Scope);
			const UK2Node_Literal* Literal = Source.Pin ? Cast<UK2Node_Literal>(Source.Pin->GetOwningNode()) : nullptr;
			const ALevelSequenceActor* Actor = Literal ? Cast<ALevelSequenceActor>(Literal->GetObjectRef()) : nullptr;
			return NumberText(Actor ? FBDSMSequence::GetLength(*Actor) : 0);
		}
		const bool bDefault = Name.StartsWith(TEXT("@"));
		const UEdGraphPin* Pin = Node->FindPin(FName(*Name.RightChop(bDefault ? 1 : 0)));
		if (!Pin)
		{
			Fail(Node, Scope, FString::Printf(TEXT("has no input %s"), *Name));
			return FString(TEXT("nil"));
		}
		if (bDefault)
		{
			FEdGraphPinType Type = TypeOf(Pin, Scope);
			Type.ContainerType = EPinContainerType::None;
			return Default(Type);
		}
		for (const TCHAR* Kind : { TEXT("BDSMGate"), TEXT("BDSMObject"), TEXT("BDSMMover"), TEXT("BDSMLight"), TEXT("BDSMButton"), TEXT("BDSMText"), TEXT("BDSMSequence"), TEXT("BDSMCharacter"), TEXT("BDSMAnimation"), TEXT("BDSMZone"), TEXT("BDSMMarker"), TEXT("BDSMSound") })
		{
			if (bOwn && Function->GetMetaData(Kind) == Name) return Thing(Kind, Pin, Scope);
		}
		return Value(Pin, Scope, Body);
	};
	FString Done = Fill(Text, Get);
	// Operators can have more inputs than the two of their function.
	if (Node->IsA<UK2Node_PromotableOperator>() || Node->IsA<UK2Node_CommutativeAssociativeBinaryOperator>())
	{
		for (const UEdGraphPin* Pin : Node->Pins)
		{
			if (Pin->Direction != EGPD_Input || IsExec(Pin) || Pin->ParentPin || Pin->PinName == FSchema::PN_Self || Function->FindPropertyByName(Pin->PinName)) continue;
			const FString Before = TEXT("(") + Done + TEXT(")");
			Done = Fill(Text, [&](const FString& Name) { return Name == TEXT("A") ? Before : Name == TEXT("B") ? Value(Pin, Scope, Body) : Get(Name); });
		}
	}
	return Done;
}

FString FBDSMBlueprint::OwnFunction(const UK2Node_CallFunction* Node, const FScope* Scope, FBody& Body, bool& bMany)
{
	const FName Name = Node->GetFunctionName();
	TArray<FString> Inputs;
	for (const UEdGraphPin* Pin : Node->Pins)
	{
		if (Pin->Direction == EGPD_Input && !IsExec(Pin) && !Pin->ParentPin && Pin->PinName != FSchema::PN_Self) Inputs.Add(FString::Printf(TEXT("[%s] = %s"), *Quoted(Pin->PinName), *Copied(Pin, Scope, Body)));
	}
	const FString Frame = Inputs.IsEmpty() ? FString(TEXT("{}")) : TEXT("{ ") + Joined(Inputs) + TEXT(" }");
	bMany = true;
	FString Before, Run;
	if (!FindOwn(Name, Frame, Node, Scope, Before, Run)) return TEXT("nil");
	if (!Before.IsEmpty()) Body.Lines.Add(Before);
	return Run;
}

bool FBDSMBlueprint::FindOwn(FName Name, const FString& Frame, const UEdGraphNode* Node, const FScope* Scope, FString& Before, FString& Run)
{
	for (const UEdGraph* Graph : Blueprint.FunctionGraphs)
	{
		if (!Graph || Graph->GetFName() != Name) continue;
		TArray<UK2Node_FunctionEntry*> Entries;
		Graph->GetNodesOfClass(Entries);
		if (Entries.IsEmpty()) continue;
		Run = FString::Printf(TEXT("B.call(N[%d], %s)"), Use(Entries[0], Inside(Entries[0], nullptr, true)), *Frame);
		return true;
	}
	TArray<UK2Node_CustomEvent*> Own;
	FBlueprintEditorUtils::GetAllNodesOfClass(&Blueprint, Own);
	for (const UK2Node_CustomEvent* Event : Own)
	{
		if (Event->CustomFunctionName != Name) continue;
		if (Event->GetNetFlags() & FUNC_Net) Fail(Event, nullptr, TEXT("must not be replicated: the Blueprint runs on the host, and BDSM's nodes act for all players"));
		// Where the event is, if it is in a collapsed node.
		const FScope* Place = nullptr;
		TArray<const UEdGraphNode*> Around;
		for (const UObject* Outer = Event->GetOuter(); Outer; Outer = Outer->GetOuter()) if (const UK2Node_Composite* Composite = Cast<UK2Node_Composite>(Outer)) Around.Insert(Composite, 0);
		for (const UEdGraphNode* One : Around) Place = Inside(One, Place);
		Before = FString::Printf(TEXT("V[%d] = %s"), NumberOf(Event, Place), *Frame);
		Run = Go(Event->FindPin(FSchema::PN_Then), Place);
		if (Run.IsEmpty()) Run = TEXT("B.step()");
		return true;
	}
	Fail(Node, Scope, NotSupported);
	return false;
}

FString FBDSMBlueprint::Timer(const UK2Node_CallFunction* Node, const FScope* Scope, FBody& Body)
{
	const UFunction* Function = Node->GetTargetFunction();
	if (!Function || Function->GetOwnerClass() != UKismetSystemLibrary::StaticClass()) return {};
	const FName Name = Function->GetFName();
	const bool bNext = Name == TEXT("K2_SetTimerForNextTickDelegate") || Name == TEXT("K2_SetTimerForNextTick");
	const bool bSet = bNext || Name == TEXT("K2_SetTimerDelegate") || Name == TEXT("K2_SetTimer");
	if (!bSet && Name != TEXT("K2_ClearTimerDelegate") && Name != TEXT("K2_ClearTimer")) return {};
	// What it runs: by the red wire of an event, by Create Event, or by a name.
	FName Own;
	bool bSelf = true;
	if (const UEdGraphPin* Red = Node->FindPin(TEXT("Delegate")))
	{
		const FPlacedPin Source = Follow(Red, Scope);
		const UEdGraphNode* From = Source.Pin ? Source.Pin->GetOwningNode() : nullptr;
		if (const UK2Node_CustomEvent* Event = Cast<UK2Node_CustomEvent>(From)) Own = Event->CustomFunctionName;
		else if (const UK2Node_CreateDelegate* Create = Cast<UK2Node_CreateDelegate>(From))
		{
			Own = Create->GetFunctionName();
			const UEdGraphPin* Object = Create->GetObjectInPin();
			bSelf = !Object || Object->LinkedTo.IsEmpty() || Object->LinkedTo[0]->GetOwningNode()->IsA<UK2Node_Self>();
		}
	}
	else
	{
		const FPlacedPin Source = Follow(Node->FindPin(TEXT("FunctionName")), Scope);
		if (Source.Pin && Source.Pin->Direction == EGPD_Input) Own = FName(*Source.Pin->DefaultValue);
		const UEdGraphPin* Object = Node->FindPin(TEXT("Object"));
		bSelf = !Object || Object->LinkedTo.IsEmpty() || Object->LinkedTo[0]->GetOwningNode()->IsA<UK2Node_Self>();
	}
	if (Own.IsNone() || !bSelf)
	{
		Fail(Node, Scope, TEXT("needs a custom event or function of this Level Blueprint"));
		return TEXT("nil");
	}
	const FString Key = Quoted(Own.ToString().ToLower()); // capital letters make no difference in names
	if (!bSet) return FString::Printf(TEXT("B.clear_timer(B.timer_of(%s))"), *Key);
	FString Before, Run;
	if (!FindOwn(Own, TEXT("{}"), Node, Scope, Before, Run)) return TEXT("nil");
	const UFunction* Target = Blueprint.SkeletonGeneratedClass ? Blueprint.SkeletonGeneratedClass->FindFunctionByName(Own) : nullptr;
	if (Target && Target->NumParms > 0) Fail(Node, Scope, TEXT("can't start something that has inputs or outputs"));
	const FString Code = FString::Printf(TEXT("function() %s return %s end"), *Before, *Run);
	if (bNext) return FString::Printf(TEXT("B.set_timer(%s, %s, 0.0001, false, 0.0)"), *Key, *Code);
	const FString Vary = Value(Node->FindPin(TEXT("InitialStartDelayVariance")), Scope, Body), First = Value(Node->FindPin(TEXT("InitialStartDelay")), Scope, Body);
	return FString::Printf(TEXT("B.set_timer(%s, %s, %s, %s, %s + B.random_float(-(%s), %s))"), *Key, *Code, *Value(Node->FindPin(TEXT("Time")), Scope, Body),
		*Value(Node->FindPin(TEXT("bLooping")), Scope, Body), *First, *Vary, *Vary);
}

FString FBDSMBlueprint::Thing(const FString& Kind, const UEdGraphPin* Pin, const FScope* Scope)
{
	const UEdGraphNode* Node = Pin->GetOwningNode();
	const FPlacedPin Source = Follow(Pin, Scope);
	const auto Wrong = [&](const FString& Text) { Fail(Node, Scope, Text); return FString(TEXT("nil")); };
	if (Kind == TEXT("BDSMSound"))
	{
		// The export brings the file along, so it must be known now.
		const FString Name = Source.Pin && Source.Pin->Direction == EGPD_Input ? Source.Pin->DefaultValue : FString();
		if (Name.IsEmpty()) return Wrong(TEXT("needs a sound: choose one of the game's, or put WAV files into the project's folder Sounds and choose one"));
		if (BDSMIsGamePath(Name))
		{
			const FBDSMAssetList& List = FBDSMAssetList::Get();
			if (!List.Sounds.IsEmpty() && !List.HasSound(Name)) return Wrong(FString::Printf(TEXT("has the sound %s, which this version of Bodycam doesn't have"), *Name));
		}
		else if (!UBDSMNodes::GetSoundNames().Contains(Name)) return Wrong(FString::Printf(TEXT("needs the file %s in the project's folder Sounds"), *Name));
		Sounds.Add(Name);
		return Quoted(Name);
	}
	if (Kind == TEXT("BDSMAnimation"))
	{
		// It must fit the character, so it must be known now.
		const FString Path = Source.Pin && Source.Pin->Direction == EGPD_Input ? Source.Pin->DefaultValue : FString();
		if (!BDSMIsGamePath(Path)) return Wrong(TEXT("needs an animation of the game: choose one here"));
		const FPlacedPin From = Follow(Node->FindPin(TEXT("Character")), Scope);
		const UK2Node_Literal* Chosen = From.Pin ? Cast<UK2Node_Literal>(From.Pin->GetOwningNode()) : nullptr;
		const ABDSMCharacter* Character = Chosen ? Cast<ABDSMCharacter>(Chosen->GetObjectRef()) : nullptr;
		const FBDSMAssetList& List = FBDSMAssetList::Get();
		if (Character && !List.Animations.IsEmpty() && List.GetSkeleton(Path) != List.GetSkeleton(Character->Mesh)) return Wrong(FString::Printf(TEXT("has an animation for another skeleton than that of %s"), *Character->GetActorLabel()));
		return Quoted(Path);
	}
	const UK2Node_Literal* Literal = Source.Pin ? Cast<UK2Node_Literal>(Source.Pin->GetOwningNode()) : nullptr;
	const AActor* Actor = Literal ? Cast<AActor>(Literal->GetObjectRef()) : nullptr;
	const FString Label = Actor ? Actor->GetActorLabel() : FString();
	if (Kind == TEXT("BDSMGate"))
	{
		if (!Actor) return Wrong(TEXT("needs a gate: drag an actor with the tag Gate from the level into this graph, and connect it"));
		const FString Name = BDSMGateOf(Actor);
		return Name.IsEmpty() ? Wrong(FString::Printf(TEXT("needs a gate, but %s has no tag Gate"), *Label)) : Quoted(Name);
	}
	if (Kind == TEXT("BDSMObject") || Kind == TEXT("BDSMMover"))
	{
		const bool bMover = Kind == TEXT("BDSMMover");
		if (!Actor) return Wrong(TEXT("needs an object: drag a mesh, game asset, character or light from the level into this graph, and connect it"));
		const FString Gate = BDSMGateOf(Actor);
		if (!Gate.IsEmpty() && !bMover) return Wrong(FString::Printf(TEXT("can't have %s, because it belongs to a gate; use Open Gate and Close Gate"), *Label));
		if (!BDSMCanMove(Actor)) return Wrong(FString::Printf(TEXT("needs a mesh, game asset, character or light, but %s is something else"), *Label));
		if (bMover) Movers.Add(Actor);
		if (Gate.IsEmpty()) Objects.Add(Actor);
		return Quoted(Gate.IsEmpty() ? Label : Gate);
	}
	if (Kind == TEXT("BDSMLight"))
	{
		if (!Actor || Actor->IsA<ABDSMActor>() || !Actor->FindComponentByClass<ULightComponentBase>()) return Wrong(TEXT("needs a light: drag one from the level into this graph, and connect it"));
		const FString Gate = BDSMGateOf(Actor);
		if (!Gate.IsEmpty()) return Wrong(FString::Printf(TEXT("can't have %s, because it belongs to a gate; use Open Gate and Close Gate"), *Label));
		Objects.Add(Actor);
		return Quoted(Label);
	}
	if (Kind == TEXT("BDSMButton")) return Actor && Actor->IsA<ABDSMButton>() ? Quoted(Label) : Wrong(TEXT("needs a BDSM Button: drag one from the level into this graph, and connect it"));
	if (Kind == TEXT("BDSMText")) return Actor && Actor->IsA<ABDSMText>() ? Quoted(Label) : Wrong(TEXT("needs a BDSM Text: drag one from the level into this graph, and connect it"));
	if (Kind == TEXT("BDSMCharacter")) return Actor && Actor->IsA<ABDSMCharacter>() ? Quoted(Label) : Wrong(TEXT("needs a BDSM Character: drag one from the level into this graph, and connect it"));
	if (Kind == TEXT("BDSMSequence"))
	{
		return Actor && Actor->IsA<ALevelSequenceActor>() ? Quoted(Label) : Wrong(TEXT("needs a Level Sequence: drag it from the Content Browser into the level, then its actor from there into this graph, and connect it"));
	}
	const bool bZone = Kind == TEXT("BDSMZone");
	if (!Actor || !Actor->IsA(bZone ? ABDSMZombieZone::StaticClass() : ABDSMMarker::StaticClass()))
	{
		return Wrong(FString::Printf(TEXT("needs a %s: drag one from the level into this graph, and connect it"), bZone ? TEXT("BDSM Zombie Zone") : TEXT("BDSM Marker")));
	}
	return Quoted(Label);
}

FString FBDSMBlueprint::FormatText(const UEdGraphNode* Node, const FScope* Scope, FBody& Body)
{
	const UK2Node_FormatText* Format = CastChecked<UK2Node_FormatText>(Node);
	TArray<FString> Inputs;
	for (int32 Index = 0; Index < Format->GetArgumentCount(); ++Index)
	{
		const FString Name = Format->GetArgumentName(Index).ToString();
		const UEdGraphPin* Pin = Format->FindArgumentPin(FName(*Name));
		// As in Unreal, one without a wire is empty.
		if (Pin) Inputs.Add(FString::Printf(TEXT("[%s] = %s"), *Quoted(Name), Pin->LinkedTo.IsEmpty() ? TEXT("\"\"") : *Value(Pin, Scope, Body)));
	}
	return FString::Printf(TEXT("B.format(%s, { %s })"), *Value(Format->GetFormatPin(), Scope, Body), *Joined(Inputs));
}

// Values ----------------------------------------------------------------------

FString FBDSMBlueprint::Value(const UEdGraphPin* Pin, const FScope* Scope, FBody& Body)
{
	if (!Pin) return TEXT("nil");
	if (Pin->bOrphanedPin)
	{
		Fail(Pin->GetOwningNode(), Scope, FString::Printf(TEXT("has an input that doesn't exist any more: %s"), *Pin->GetDisplayName().ToString()));
		return TEXT("nil");
	}
	const FPlacedPin Source = Follow(Pin, Scope);
	if (!Source.Pin)
	{
		Fail(Pin->GetOwningNode(), Scope, NotSupported);
		return TEXT("nil");
	}
	const FString Text = Source.Pin->Direction == EGPD_Input ? Input(Source, Body) : Output(Source, Body);
	return Source.Part.IsEmpty() ? Text : FString::Printf(TEXT("(%s).%s"), *Text, *Source.Part);
}

FString FBDSMBlueprint::Copied(const UEdGraphPin* Pin, const FScope* Scope, FBody& Body)
{
	const FString Text = Value(Pin, Scope, Body);
	return Pin && TypeOf(Pin, Scope).IsArray() ? TEXT("B.copy(") + Text + TEXT(")") : Text;
}

FString FBDSMBlueprint::Input(const FPlacedPin& Place, FBody& Body)
{
	const UEdGraphPin* Pin = Place.Pin;
	const FEdGraphPinType Type = TypeOf(Pin, Place.Scope);
	if (!Pin->SubPins.IsEmpty() && IsKnown(Type))
	{
		const bool bRotator = IsStruct(Type, TBaseStructure<FRotator>::Get());
		const TArray<FString> Order = bRotator ? TArray<FString>{ TEXT("Pitch"), TEXT("Yaw"), TEXT("Roll") } : TArray<FString>{ TEXT("X"), TEXT("Y"), TEXT("Z") };
		TArray<FString> Parts;
		for (const FString& One : Order) for (const UEdGraphPin* Sub : Pin->SubPins) if (PartOf(Sub) == One) Parts.Add(Value(Sub, Place.Scope, Body));
		return FString::Printf(TEXT("%s(%s)"), bRotator ? TEXT("B.rotator") : TEXT("B.vector"), *Joined(Parts));
	}
	// Unreal compares players as objects of any kind.
	if (Type.PinCategory == FSchema::PC_Object && Type.PinSubCategoryObject == UObject::StaticClass() && !Type.IsContainer() && !Pin->DefaultObject) return TEXT("false");
	FString Lua;
	const FString Text = Type.PinCategory == FSchema::PC_Text ? Pin->DefaultTextValue.ToString() : Pin->DefaultValue;
	if (Type.IsArray() && IsKnown(Type)) return TEXT("{}");
	if (Pin->SubPins.IsEmpty() && Constant(Type, Text, Lua)) return Lua;
	Fail(Pin->GetOwningNode(), Place.Scope, FString::Printf(TEXT("has an input that can't be used in Bodycam: %s"), *Pin->GetDisplayName().ToString()));
	return TEXT("nil");
}

FString FBDSMBlueprint::Target(const UEdGraphPin* Pin, const FScope* Scope)
{
	const FPlacedPin Source = Follow(Pin, Scope);
	const UEdGraphNode* Node = Source.Pin ? Source.Pin->GetOwningNode() : nullptr;
	const bool bFunction = Source.Scope && Source.Scope->bFunction;
	if (Node && Node->IsA<UK2Node_TemporaryVariable>()) return FString::Printf(TEXT("%s[%d]"), bFunction ? TEXT("L") : TEXT("V"), NumberOf(Node, Source.Scope));
	const UK2Node_VariableGet* Get = Cast<UK2Node_VariableGet>(Node);
	if (!Get || !Source.Part.IsEmpty() || (!IsLocal(Get) && (!Get->VariableReference.IsSelfContext() || !VariableNames.Contains(Get->GetVarName())))) return {};
	return FString::Printf(TEXT("%s[%s]"), IsLocal(Get) ? TEXT("L") : TEXT("V"), *Quoted(Get->GetVarName()));
}

FString FBDSMBlueprint::Output(const FPlacedPin& Place, FBody& Body)
{
	const UEdGraphPin* Pin = Place.Pin;
	const UEdGraphNode* Node = Pin->GetOwningNode();
	const FScope* Scope = Place.Scope;
	const TCHAR* Store = Scope && Scope->bFunction ? TEXT("L") : TEXT("V");
	const FEdGraphPinType Type = TypeOf(Pin, Scope);
	const FString First = Default(Type);
	const FString Name = Quoted(Pin->PinName);
	if (const UK2Node_Variable* Variable = Cast<UK2Node_Variable>(Node))
	{
		if (IsLocal(Variable) && IsKnown(Type)) return FString::Printf(TEXT("L[%s]"), *Quoted(Variable->GetVarName()));
		if (!IsLocal(Variable) && Variable->VariableReference.IsSelfContext() && VariableNames.Contains(Variable->GetVarName())) return FString::Printf(TEXT("V[%s]"), *Quoted(Variable->GetVarName()));
		Fail(Node, Scope, NotSupported);
		return TEXT("nil");
	}
	if (!IsKnown(Type))
	{
		Fail(Node, Scope, FString::Printf(TEXT("has an output that can't be used in Bodycam: %s"), *Pin->GetDisplayName().ToString()));
		return TEXT("nil");
	}
	if (Node->IsA<UK2Node_TemporaryVariable>()) return FString::Printf(TEXT("B.known(%s[%d], %s)"), Store, NumberOf(Node, Scope), *First);
	if (Node->IsA<UK2Node_FunctionEntry>()) return FString::Printf(TEXT("B.known(L[%s], %s)"), *Name, *First);
	if (Node->IsA<UK2Node_Event>()) return FString::Printf(TEXT("B.out(V[%d], %s, %s)"), NumberOf(Node, Scope), *Name, *First);

	const UK2Node_CallFunction* Function = Cast<UK2Node_CallFunction>(Node);
	const auto IsMany = [&]
	{
		if (Function->FunctionReference.IsSelfContext()) return true;
		const UFunction* Known = Function->GetTargetFunction();
		const FString* Text = Known ? GetBDSMFunctions().Find(Known->GetFName()) : nullptr;
		return Text && Text->StartsWith(TEXT("="));
	};
	if (Function && !IsPure(Node))
	{
		const FString Given = FString::Printf(TEXT("%s[%d]"), Store, NumberOf(Node, Scope));
		return IsMany() ? FString::Printf(TEXT("B.out(%s, %s, %s)"), *Given, *Name, *First) : FString::Printf(TEXT("B.known(%s, %s)"), *Given, *First);
	}

	// A node without a white wire: its value is a local in the function that needs it.
	const FPlacedNode Placed(Node, Scope);
	FString Local;
	if (const FString* Known = Body.Known.Find(Placed)) Local = *Known;
	else
	{
		if (Body.Open.Contains(Placed))
		{
			Fail(Node, Scope, TEXT("needs its own result"));
			return TEXT("nil");
		}
		Body.Open.Add(Placed);
		FString Text;
		bool bMany;
		if (Function) Text = Call(Function, Scope, Body, bMany);
		else if (Node->IsA<UK2Node_FormatText>()) Text = FormatText(Node, Scope, Body);
		else if (const UK2Node_GetArrayItem* Item = Cast<UK2Node_GetArrayItem>(Node))
		{
			Text = Value(Item->GetTargetArrayPin(), Scope, Body);
			Text = FString::Printf(TEXT("B.at(%s, %s, %s)"), *Text, *Value(Item->GetIndexPin(), Scope, Body), *First);
		}
		else if (Node->IsA<UK2Node_MakeArray>())
		{
			TArray<FString> Items;
			for (const UEdGraphPin* One : Node->Pins) if (One->Direction == EGPD_Input && !One->ParentPin) Items.Add(Value(One, Scope, Body));
			Text = TEXT("{ ") + Joined(Items) + TEXT(" }");
		}
		else if (const UK2Node_EnumEquality* Same = Cast<UK2Node_EnumEquality>(Node))
		{
			Text = Value(Same->GetInput1Pin(), Scope, Body);
			Text += (Node->IsA<UK2Node_EnumInequality>() ? TEXT(" ~= ") : TEXT(" == ")) + Value(Same->GetInput2Pin(), Scope, Body);
		}
		else if (const UK2Node_Select* Select = Cast<UK2Node_Select>(Node))
		{
			const UEdGraphPin* Index = Select->GetIndexPin();
			const bool bBoolean = TypeOf(Index, Scope).PinCategory == FSchema::PC_Boolean;
			TArray<UEdGraphPin*> Options;
			Select->GetOptionPins(Options);
			TArray<FString> Items;
			for (int32 Number = 0; Number < Options.Num(); ++Number)
			{
				const FString Key = bBoolean ? FString(Number ? TEXT("true") : TEXT("false"))
					: FString::Printf(TEXT("%lld"), Select->GetEnum() ? Select->GetEnum()->GetValueByNameString(Options[Number]->PinName.ToString()) : int64(Number));
				Items.Add(FString::Printf(TEXT("[%s] = %s"), *Key, *Value(Options[Number], Scope, Body)));
			}
			Text = FString::Printf(TEXT("B.known(({ %s })[%s], %s)"), *Joined(Items), *Value(Index, Scope, Body), *First);
		}
		else
		{
			Fail(Node, Scope, Refusal(Node));
			Text = TEXT("nil");
		}
		Body.Open.Remove(Placed);
		Local = FString::Printf(TEXT("v%d"), Body.Known.Num() + 1);
		Body.Lines.Add(FString::Printf(TEXT("local %s = %s"), *Local, *Text));
		Body.Known.Add(Placed, Local);
	}
	return Function && IsMany() ? FString::Printf(TEXT("B.out(%s, %s, %s)"), *Local, *Name, *First) : Local;
}

// The script ------------------------------------------------------------------

FString FBDSMBlueprint::MakeScript() const
{
	FString Text;
	const TSharedPtr<IPlugin> Plugin = IPluginManager::Get().FindPlugin(TEXT("BDSMDevKit"));
	if (!Plugin || !FFileHelper::LoadFileToString(Text, *(Plugin->GetBaseDir() / TEXT("Resources/Blueprint.lua")))) return {};
	Text += TEXT("\n-- The Level Blueprint ---------------------------------------------------------\n\nfunction B.variables()\n    return {");
	for (const FString& Variable : Variables) Text += TEXT("\n        ") + Variable + TEXT(",");
	Text += Variables.IsEmpty() ? TEXT("}\nend\n") : TEXT("\n    }\nend\n");
	for (const FString& Function : Functions) Text += TEXT("\n") + Function;
	Text += FString::Printf(TEXT("\nreturn function(map)\n    B.attach(map, %s)\n"), Start ? *FString::Printf(TEXT("N[%d]"), Start) : TEXT("nil"));
	for (const FString& Event : Events) Text += Event + TEXT("\n");
	if (!Sounds.IsEmpty())
	{
		TArray<FString> Names;
		for (const FString& Name : Sounds) Names.Add(Quoted(Name));
		Text += TEXT("    B.sounds(map, { ") + Joined(Names) + TEXT(" })\n");
	}
	return Text + TEXT("end\n");
}

void FBDSMBlueprint::CheckWhenCompiled()
{
	UBDSMBlueprintCheck* Check = NewObject<UBDSMBlueprintCheck>();
	Check->AddToRoot();
	FBlueprintCompilationManager::RegisterCompilerExtension(ULevelScriptBlueprint::StaticClass(), Check);
}

void UBDSMBlueprintCheck::ProcessBlueprintCompiled(const FKismetCompilerContext& Context, const FBlueprintCompiledData& Data)
{
	// Other levels aren't for BDSM.
	if (!FBDSMBlueprint::IsForGame(Context.Blueprint)) return;
	for (const FBDSMNodeProblem& One : FBDSMBlueprint(*Context.Blueprint).Problems) Context.MessageLog.Error(*(TEXT("@@ ") + One.Text), One.Node);
}

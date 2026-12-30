#include "BDSMBlueprint.h"

#include "BDSMActors.h"
#include "BDSMBlueprintCheck.h"
#include "BDSMMap.h"
#include "BDSMNodes.h"
#include "BlueprintCompilationManager.h"
#include "EdGraphSchema_K2.h"
#include "Engine/Level.h"
#include "Engine/LevelScriptBlueprint.h"
#include "K2Node_ActorBoundEvent.h"
#include "K2Node_CallFunction.h"
#include "K2Node_Event.h"
#include "K2Node_ExecutionSequence.h"
#include "K2Node_IfThenElse.h"
#include "K2Node_Knot.h"
#include "K2Node_Literal.h"
#include "K2Node_VariableGet.h"
#include "K2Node_VariableSet.h"
#include "Kismet2/BlueprintEditorUtils.h"
#include "Kismet2/CompilerResultsLog.h"
#include "KismetCompiler.h"

namespace
{
	const TCHAR* const NotSupported = TEXT("can't be used in Bodycam");

	// Unreal's own functions, with the names of their inputs.
	const TMap<FName, FString>& GetFunctions()
	{
		static const TMap<FName, FString> Functions = {
			{ TEXT("PrintString"), TEXT("log({InString})") },
			{ TEXT("Not_PreBool"), TEXT("not {A}") },
			{ TEXT("BooleanAND"), TEXT("{A} and {B}") },
			{ TEXT("BooleanOR"), TEXT("{A} or {B}") },
			{ TEXT("Add_IntInt"), TEXT("{A} + {B}") },
			{ TEXT("Less_IntInt"), TEXT("{A} < {B}") },
			{ TEXT("Greater_IntInt"), TEXT("{A} > {B}") },
			{ TEXT("EqualEqual_IntInt"), TEXT("{A} == {B}") },
			{ TEXT("Conv_IntToString"), TEXT("tostring({InInt})") },
			{ TEXT("Concat_StrStr"), TEXT("{A} .. {B}") },
		};
		return Functions;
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

	FString TitleOf(const UEdGraphNode* Node)
	{
		FString Title = Node->GetNodeTitle(ENodeTitleType::ListView).ToString();
		Title.ReplaceCharInline('\n', ' ');
		return Title.Replace(TEXT("\r"), TEXT(""));
	}

	// Where a wire comes from or goes to, past the points that only bend it.
	const UEdGraphPin* Follow(const UEdGraphPin* Pin)
	{
		const EEdGraphPinDirection Side = Pin->Direction;
		TSet<const UEdGraphNode*> Seen;
		while (Pin && !Pin->LinkedTo.IsEmpty())
		{
			Pin = Pin->LinkedTo[0];
			const UK2Node_Knot* Knot = Cast<UK2Node_Knot>(Pin->GetOwningNode());
			if (!Knot) return Pin;
			if (Seen.Contains(Knot)) return nullptr;
			Seen.Add(Knot);
			Pin = Side == EGPD_Output ? Knot->GetOutputPin() : Knot->GetInputPin();
		}
		return nullptr;
	}

	bool IsPure(const UEdGraphNode* Node)
	{
		const UK2Node* Own = Cast<UK2Node>(Node);
		return Own && Own->IsNodePure();
	}

	const TCHAR* const Head = TEXT(R"LUA(-- Made by BDSM DevKit from the Level Blueprint. Each export writes this file again: change the Blueprint instead.
local BDSM = require("BDSM")

local LIMIT = 1000000 -- nodes in one go, as in Unreal
local match -- the one that runs now
local V = {} -- the Blueprint's variables
local waiting = {} -- the Delay nodes that are running
local N = {} -- the nodes
local steps, running = 0, false

local function log(text) print(("[Blueprint] %s\n"):format(text)) end

local function message(text)
    for _, player in ipairs(BDSM.players()) do BDSM.message(text, player.controller) end
end

local function step()
    steps = steps + 1
    if steps > LIMIT then error("the Level Blueprint has an endless loop", 0) end
end

local function run(node)
    if running then return node() end
    steps, running = 0, true
    local ok, problem = pcall(node)
    running = false
    if not ok then log("ERROR: " .. tostring(problem)) end
end

local function delay(id, seconds, node)
    if waiting[id] then return end
    waiting[id] = true
    local own = match
    match:every(math.max(1, math.floor(seconds * 1000)), function()
        if own == match then
            waiting[id] = nil
            run(node)
        end
        return true
    end)
end
)LUA");

	// Only the host runs the Blueprint. Each match starts with new variables.
	const TCHAR* const Foot = TEXT(R"LUA(
local function start(now, node)
    if now.role == "guest" then return end
    if now ~= match then match, V, waiting = now, variables(), {} end
    if node then run(node) end
end

return function(map)
    local own = map.on_start
    map.on_start = function(now)
        if own then own(now) end
        start(now, BEGIN)
    end
)LUA");
}

FBDSMBlueprint::FBDSMBlueprint(const UBlueprint& InBlueprint) : Blueprint(InBlueprint)
{
	AddVariables();
	for (const UEdGraph* Graph : Blueprint.UbergraphPages)
	{
		for (const UEdGraphNode* Node : Graph->Nodes)
		{
			if (Node && Node->IsA<UK2Node_Event>() && Node->IsNodeEnabled()) AddEvent(Node);
		}
	}
	for (int32 Index = 0; Index < Waiting.Num(); ++Index) AddNode(Waiting[Index]);
}

void FBDSMBlueprint::Fail(const UEdGraphNode* Node, const FString& Text)
{
	const bool bKnown = Problems.ContainsByPredicate([&](const FBDSMNodeProblem& One) { return One.Node == Node && One.Text == Text; });
	if (!bKnown) Problems.Add({ Text, Node });
}

void FBDSMBlueprint::AddVariables()
{
	const UClass* Class = Blueprint.GeneratedClass;
	const UObject* Defaults = Class ? Class->GetDefaultObject(false) : nullptr;
	for (const FBPVariableDescription& Variable : Blueprint.NewVariables)
	{
		FString Text = Variable.DefaultValue, Lua;
		const FProperty* Property = Defaults ? FindFProperty<FProperty>(Class, Variable.VarName) : nullptr;
		if (Property) FBlueprintEditorUtils::PropertyValueToString(Property, reinterpret_cast<const uint8*>(Defaults), Text);
		// One of another type only matters if a node uses it, and is reported there.
		if (!Constant(Variable.VarType, Text, Lua)) continue;
		VariableNames.Add(Variable.VarName);
		Variables.Add(FString::Printf(TEXT("[%s] = %s"), *Quoted(Variable.VarName.ToString()), *Lua));
	}
}

int32 FBDSMBlueprint::Use(const UEdGraphNode* Node)
{
	if (const int32* Known = Numbers.Find(Node)) return *Known;
	Waiting.Add(Node);
	return Numbers.Add(Node, Waiting.Num());
}

FString FBDSMBlueprint::Go(const UEdGraphPin* Pin)
{
	const UEdGraphPin* Next = Pin ? Follow(Pin) : nullptr;
	return Next ? FString::Printf(TEXT("N[%d]()"), Use(Next->GetOwningNode())) : FString();
}

void FBDSMBlueprint::AddEvent(const UEdGraphNode* Node)
{
	const UEdGraphPin* Then = Node->FindPin(UEdGraphSchema_K2::PN_Then);
	const UEdGraphPin* First = Then ? Follow(Then) : nullptr;
	if (!First) return;
	if (const UK2Node_ActorBoundEvent* Bound = Cast<UK2Node_ActorBoundEvent>(Node))
	{
		const AActor* Actor = Bound->GetReferencedLevelActor();
		if (!Actor) return Fail(Node, TEXT("belongs to an actor that the level doesn't have any more"));
		if (!Actor->IsA<ABDSMTrigger>() && !Actor->IsA<ABDSMButton>()) return Fail(Node, NotSupported);
		Events.Add(FString::Printf(TEXT("    map:on_event(%s, function(event) start(event.match, N[%d]) end) -- %s"),
			*Quoted(Actor->GetActorLabel()), Use(First->GetOwningNode()), *TitleOf(Node)));
		return;
	}
	const UK2Node_Event* Event = CastChecked<UK2Node_Event>(Node);
	if (Event->GetClass() != UK2Node_Event::StaticClass() || Event->GetFunctionName() != TEXT("ReceiveBeginPlay")) return Fail(Node, NotSupported);
	Start = Use(First->GetOwningNode());
}

void FBDSMBlueprint::AddNode(const UEdGraphNode* Node)
{
	FBody Body;
	const FString Last = [&]() -> FString
	{
		if (!Node->IsNodeEnabled())
		{
			Fail(Node, TEXT("is disabled; delete it or enable it"));
			return {};
		}
		if (const UK2Node_IfThenElse* Branch = Cast<UK2Node_IfThenElse>(Node))
		{
			const FString Condition = Value(Branch->GetConditionPin(), Body);
			return FString::Printf(TEXT("if %s then return %s else return %s end"), *Condition, *Go(Branch->GetThenPin()), *Go(Branch->GetElsePin()));
		}
		if (Node->IsA<UK2Node_ExecutionSequence>())
		{
			for (const UEdGraphPin* Pin : Node->Pins)
			{
				const FString Next = Pin->Direction == EGPD_Output ? Go(Pin) : FString();
				if (!Next.IsEmpty()) Body.Lines.Add(Next);
			}
			return {};
		}
		if (const UK2Node_VariableSet* Set = Cast<UK2Node_VariableSet>(Node))
		{
			const FName Name = Set->GetVarName();
			if (!Set->VariableReference.IsSelfContext() || !VariableNames.Contains(Name)) Fail(Node, NotSupported);
			else
			{
				const FString New = Value(Set->FindPin(Name, EGPD_Input), Body);
				Body.Lines.Add(FString::Printf(TEXT("V[%s] = %s"), *Quoted(Name.ToString()), *New));
			}
			return TEXT("return ") + Go(Node->FindPin(UEdGraphSchema_K2::PN_Then));
		}
		if (const UK2Node_CallFunction* Function = Cast<UK2Node_CallFunction>(Node))
		{
			const FString Next = Go(Node->FindPin(UEdGraphSchema_K2::PN_Then));
			if (Function->GetFunctionName() == TEXT("Delay"))
			{
				const FString Seconds = Value(Node->FindPin(TEXT("Duration")), Body);
				Body.Lines.Add(FString::Printf(TEXT("delay(%d, %s, function() return %s end)"), Numbers[Node], *Seconds, *Next));
				return {};
			}
			const FString Text = Call(Function, Body);
			Body.Lines.Add(Text);
			return TEXT("return ") + Next;
		}
		Fail(Node, NotSupported);
		return {};
	}();
	FString Text = FString::Printf(TEXT("N[%d] = function() -- %s\n    step()\n"), Numbers[Node], *TitleOf(Node));
	for (const FString& Line : Body.Lines) Text += TEXT("    ") + Line + TEXT("\n");
	if (!Last.IsEmpty() && Last != TEXT("return ")) Text += TEXT("    ") + Last + TEXT("\n");
	Functions.Add(Text + TEXT("end\n"));
}

FString FBDSMBlueprint::Call(const UK2Node_CallFunction* Node, FBody& Body)
{
	const UFunction* Function = Node->GetTargetFunction();
	const UClass* Owner = Function ? Function->GetOwnerClass() : nullptr;
	const bool bOwn = Owner == UBDSMNodes::StaticClass();
	const FString* Known = Owner && Owner->GetOutermost()->GetName() == TEXT("/Script/Engine") ? GetFunctions().Find(Function->GetFName()) : nullptr;
	FString Text = bOwn ? Function->GetMetaData(TEXT("BDSMLua")) : Known ? *Known : FString();
	if (Text.IsEmpty())
	{
		Fail(Node, NotSupported);
		return TEXT("nil");
	}
	const FString GatePin = bOwn ? Function->GetMetaData(TEXT("BDSMGate")) : FString();
	FString Done;
	for (int32 From; Text.FindChar('{', From); )
	{
		int32 To = From;
		while (To < Text.Len() && Text[To] != '}') ++To;
		const FString Name = Text.Mid(From + 1, To - From - 1);
		const UEdGraphPin* Pin = Node->FindPin(FName(*Name), EGPD_Input);
		if (!Pin) Fail(Node, FString::Printf(TEXT("has no input %s"), *Name));
		Done += Text.Left(From) + (!Pin ? FString() : Name == GatePin ? Gate(Pin) : Value(Pin, Body));
		Text.RightChopInline(To + 1);
	}
	return Done + Text;
}

FString FBDSMBlueprint::Gate(const UEdGraphPin* Pin)
{
	const UEdGraphNode* Node = Pin->GetOwningNode();
	const UEdGraphPin* Source = Follow(Pin);
	const UK2Node_Literal* Literal = Source ? Cast<UK2Node_Literal>(Source->GetOwningNode()) : nullptr;
	const AActor* Actor = Literal ? Cast<AActor>(Literal->GetObjectRef()) : nullptr;
	if (!Actor)
	{
		Fail(Node, TEXT("needs a gate: drag an actor with the tag Gate from the level into this graph, and connect it"));
		return TEXT("nil");
	}
	const FString Name = BDSMGateOf(Actor);
	if (Name.IsEmpty()) Fail(Node, FString::Printf(TEXT("needs a gate, but %s has no tag Gate"), *Actor->GetActorLabel()));
	return Quoted(Name);
}

FString FBDSMBlueprint::Value(const UEdGraphPin* Pin, FBody& Body)
{
	if (!Pin) return TEXT("nil");
	const UEdGraphNode* Reader = Pin->GetOwningNode();
	if (Pin->bOrphanedPin || !Pin->SubPins.IsEmpty())
	{
		Fail(Reader, FString::Printf(TEXT("has an input that can't be used in Bodycam: %s"), *Pin->GetDisplayName().ToString()));
		return TEXT("nil");
	}
	if (Pin->LinkedTo.IsEmpty()) return Default(Pin);
	const UEdGraphPin* Source = Follow(Pin);
	const UEdGraphNode* Node = Source ? Source->GetOwningNode() : nullptr;
	if (const UK2Node_Variable* Variable = Cast<UK2Node_Variable>(Node))
	{
		if (Variable->VariableReference.IsSelfContext() && VariableNames.Contains(Variable->GetVarName())) return FString::Printf(TEXT("V[%s]"), *Quoted(Variable->GetVarNameString()));
	}
	else if (const UK2Node_CallFunction* Function = Cast<UK2Node_CallFunction>(Node); Function && IsPure(Node))
	{
		if (const FString* Known = Body.Known.Find(Node)) return *Known;
		if (Body.Open.Contains(Node))
		{
			Fail(Node, TEXT("needs its own result"));
			return TEXT("nil");
		}
		Body.Open.Add(Node);
		const FString Text = Call(Function, Body);
		Body.Open.Remove(Node);
		const FString Name = FString::Printf(TEXT("v%d"), Body.Known.Num() + 1);
		Body.Lines.Add(FString::Printf(TEXT("local %s = %s"), *Name, *Text));
		return Body.Known.Add(Node, Name);
	}
	Fail(Node ? Node : Reader, NotSupported);
	return TEXT("nil");
}

FString FBDSMBlueprint::Default(const UEdGraphPin* Pin)
{
	FString Lua;
	const FString Text = Pin->PinType.PinCategory == UEdGraphSchema_K2::PC_Text ? Pin->DefaultTextValue.ToString() : Pin->DefaultValue;
	if (Constant(Pin->PinType, Text, Lua)) return Lua;
	Fail(Pin->GetOwningNode(), FString::Printf(TEXT("has an input that can't be used in Bodycam: %s"), *Pin->GetDisplayName().ToString()));
	return TEXT("nil");
}

bool FBDSMBlueprint::Constant(const FEdGraphPinType& Type, const FString& Text, FString& Lua) const
{
	if (Type.ContainerType != EPinContainerType::None) return false;
	const FName Kind = Type.PinCategory;
	if (Kind == UEdGraphSchema_K2::PC_Boolean) Lua = Text.ToBool() ? TEXT("true") : TEXT("false");
	else if (Kind == UEdGraphSchema_K2::PC_Int) Lua = FString::FromInt(FCString::Atoi(*Text));
	else if (Kind == UEdGraphSchema_K2::PC_Real) Lua = FString::SanitizeFloat(FCString::Atod(*Text));
	else if (Kind == UEdGraphSchema_K2::PC_String || Kind == UEdGraphSchema_K2::PC_Name || Kind == UEdGraphSchema_K2::PC_Text) Lua = Quoted(Text);
	else return false;
	return true;
}

FString FBDSMBlueprint::MakeScript() const
{
	const FString Begin = Start ? FString::Printf(TEXT("N[%d]"), Start) : TEXT("nil");
	FString Text = FString(Head) + TEXT("\nlocal function variables()\n    return {");
	for (const FString& Variable : Variables) Text += TEXT("\n        ") + Variable + TEXT(",");
	Text += Variables.IsEmpty() ? TEXT("}\nend\n") : TEXT("\n    }\nend\n");
	for (const FString& Function : Functions) Text += TEXT("\n") + Function;
	Text += FString(Foot).Replace(TEXT("BEGIN"), *Begin, ESearchCase::CaseSensitive);
	for (const FString& Event : Events) Text += Event + TEXT("\n");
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
	const ULevelScriptBlueprint* Own = Cast<ULevelScriptBlueprint>(Context.Blueprint);
	const ULevel* Level = Own ? Own->GetLevel() : nullptr;
	// Other levels aren't for BDSM.
	if (!Level || !Level->Actors.ContainsByPredicate([](const AActor* Actor) { return Actor && Actor->IsA<ABDSMMapSettings>(); })) return;
	for (const FBDSMNodeProblem& One : FBDSMBlueprint(*Own).Problems) Context.MessageLog.Error(*(TEXT("@@ ") + One.Text), One.Node);
}

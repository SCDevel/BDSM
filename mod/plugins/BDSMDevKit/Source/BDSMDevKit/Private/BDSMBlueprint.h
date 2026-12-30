#pragma once

#include "CoreMinimal.h"

class AActor;
class FProperty;
class UBlueprint;
class UEdGraph;
class UEdGraphNode;
class UEdGraphPin;
class UK2Node_CallFunction;
struct FBPVariableDescription;
struct FEdGraphPinType;

/** Something in a Blueprint that can't work in Bodycam. */
struct FBDSMNodeProblem
{
	FString Text;
	const UEdGraphNode* Node = nullptr;
};

/**
 * Translates a Level Blueprint into a script for BDSM, because Bodycam can't load the Blueprint itself.
 * Each node with a white wire becomes a function, and each node without one a local value in the functions that need it.
 * Macros and collapsed nodes are followed inside, as if their nodes were in the graph. The part of the script that is always
 * the same is Resources/Blueprint.lua.
 */
class BDSMDEVKIT_API FBDSMBlueprint
{
public:
	explicit FBDSMBlueprint(const UBlueprint& Blueprint);
	FBDSMBlueprint(const FBDSMBlueprint&) = delete;
	FBDSMBlueprint& operator=(const FBDSMBlueprint&) = delete;

	/** The script. Only useful if there are no problems. */
	FString MakeScript() const;

	/** Lua for a value of a variable, or nothing if scripts can't have its type. */
	static FString ToLua(const FProperty* Property, const void* Value);

	TArray<FBDSMNodeProblem> Problems;

	/** The actors that nodes hide, show or move by themselves, those that nodes move, also with a gate, and the files in the folder Sounds that nodes play. */
	TSet<const AActor*> Objects, Movers;
	TSet<FString> Sounds;

	/** Finds mistakes while Unreal compiles the Level Blueprint of a map for BDSM. */
	static void CheckWhenCompiled();

	/** Whether it is the Level Blueprint of a map for BDSM. */
	static bool IsForGame(const UBlueprint* Blueprint);

	/** Whether scripts can have a node of this kind. Function: the one that it calls, or its event. Its wires and inputs can still be wrong. */
	static bool CanHave(const UClass* Kind, const UFunction* Function);
	/** The same for all nodes of a macro. */
	static bool CanHave(const UEdGraph* Macro);
	/** The same for an event of an actor of the level. */
	static bool CanHaveEvent(FName Name);
	static bool CanCall(const UFunction* Function);
	static bool IsKnown(const FEdGraphPinType& Type);

	/** Takes the nodes that can't be used in Bodycam out of the menu of such a Level Blueprint. */
	static void StartMenu();
	static void StopMenu();

private:
	/** Where a node is: in the event graph, in a function, or inside of a macro or collapsed node there. */
	struct FScope
	{
		const FScope* Parent = nullptr;
		const UEdGraphNode* Instance = nullptr; // the macro or collapsed node, or the start of the function
		bool bFunction = false;
	};
	using FPlacedNode = TPair<const UEdGraphNode*, const FScope*>;

	struct FPlacedPin
	{
		const UEdGraphPin* Pin = nullptr;
		const FScope* Scope = nullptr;
		FString Part; // X, Y or Z of a split vector, or Pitch, Yaw or Roll of a rotator
	};

	/** The function of one node while it is written. */
	struct FBody
	{
		TArray<FString> Lines;
		TMap<FPlacedNode, FString> Known; // the locals of the nodes without a white wire
		TSet<FPlacedNode> Open;           // those that are being written, to find circles
	};

	void Fail(const UEdGraphNode* Node, const FScope* Scope, const FString& Text);
	const FScope* Inside(const UEdGraphNode* Instance, const FScope* Parent, bool bFunction = false);

	void AddVariables();
	void AddEvents(const UEdGraph* Graph, const FScope* Scope);
	void AddEvent(const UEdGraphNode* Node, const FScope* Scope);
	void AddNode(const FPlacedNode& Placed);
	/** Writes what a node does into Body, and returns the last line. */
	FString Statement(const UEdGraphNode* Node, const FScope* Scope, FBody& Body);
	void AddFunction(const UEdGraphNode* Node, const FScope* Scope, FBody& Body);

	/** The number of a node, for what it gives back. */
	int32 NumberOf(const UEdGraphNode* Node, const FScope* Scope);
	/** The function of a node, which is written later. */
	int32 Use(const UEdGraphNode* Node, const FScope* Scope);

	/** Follows a wire to the node that counts: past bends, and into and out of macros and collapsed nodes. */
	FPlacedPin Follow(const UEdGraphPin* Pin, const FScope* Scope);

	/** The Lua that goes on along a white wire, or nothing at its end. */
	FString Go(const UEdGraphPin* Pin, const FScope* Scope);

	/** The Lua for what an input gets. */
	FString Value(const UEdGraphPin* Pin, const FScope* Scope, FBody& Body);
	FString Input(const FPlacedPin& Place, FBody& Body);
	FString Output(const FPlacedPin& Place, FBody& Body);
	/** The same as a value of its own, so that changing it later changes nothing else. */
	FString Copied(const UEdGraphPin* Pin, const FScope* Scope, FBody& Body);
	/** The variable that a node changes, or nothing. */
	FString Target(const UEdGraphPin* Pin, const FScope* Scope);

	/** What a function gives back. bMany: a table with the outputs by name. */
	FString Call(const UK2Node_CallFunction* Node, const FScope* Scope, FBody& Body, bool& bMany);
	FString OwnFunction(const UK2Node_CallFunction* Node, const FScope* Scope, FBody& Body, bool& bMany);
	/** Finds a function or event of this Blueprint. Before: the line that gives it its inputs. Run: what starts it. */
	bool FindOwn(FName Name, const FString& Frame, const UEdGraphNode* Node, const FScope* Scope, FString& Before, FString& Run);
	/** The Lua for a node that starts or ends a timer by event or by name, or nothing for others. */
	FString Timer(const UK2Node_CallFunction* Node, const FScope* Scope, FBody& Body);
	FString Fill(FString Text, TFunctionRef<FString(const FString&)> Get) const;
	/** The name of what a node of BDSM needs from the level: "BDSMGate", "BDSMObject", "BDSMMover", "BDSMLight", "BDSMSequence", "BDSMCharacter", "BDSMAnimation", "BDSMZone", "BDSMMarker" or "BDSMSound". */
	FString Thing(const FString& Kind, const UEdGraphPin* Pin, const FScope* Scope);
	FString FormatText(const UEdGraphNode* Node, const FScope* Scope, FBody& Body);

	FEdGraphPinType TypeOf(const UEdGraphPin* Pin, const FScope* Scope) const;
	/** Lua for the value that a type has at first. */
	static FString Default(const FEdGraphPinType& Type);
	/** Lua for a value as Unreal writes it. */
	static bool Constant(const FEdGraphPinType& Type, const FString& Text, FString& Lua);

	const UBlueprint& Blueprint;
	TArray<TUniquePtr<FScope>> Scopes;
	TMap<FPlacedNode, int32> Numbers;
	TSet<FPlacedNode> Used;
	TArray<FPlacedNode> Waiting;
	TArray<FString> Variables, Functions, Events;
	TSet<FName> VariableNames;
	int32 Start = 0;
};

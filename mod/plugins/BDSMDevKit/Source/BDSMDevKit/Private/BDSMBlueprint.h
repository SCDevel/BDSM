#pragma once

#include "CoreMinimal.h"

class AActor;
class UBlueprint;
class UEdGraphNode;
class UEdGraphPin;
class UK2Node_CallFunction;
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
 */
class FBDSMBlueprint
{
public:
	explicit FBDSMBlueprint(const UBlueprint& Blueprint);

	/** The script. Only useful if there are no problems. */
	FString MakeScript() const;

	TArray<FBDSMNodeProblem> Problems;

	/** Finds mistakes while Unreal compiles the Level Blueprint of a map for BDSM. */
	static void CheckWhenCompiled();

private:
	/** The function of one node while it is written. */
	struct FBody
	{
		TArray<FString> Lines;
		TMap<const UEdGraphNode*, FString> Known; // the locals of the nodes without a white wire
		TSet<const UEdGraphNode*> Open;           // those that are being written, to find circles
	};

	void Fail(const UEdGraphNode* Node, const FString& Text);
	void AddVariables();
	void AddEvent(const UEdGraphNode* Node);
	void AddNode(const UEdGraphNode* Node);

	/** The function of a node, which is written later. */
	int32 Use(const UEdGraphNode* Node);

	/** The Lua that goes on along a white wire, or nothing at its end. */
	FString Go(const UEdGraphPin* Pin);

	/** The Lua for what an input gets. */
	FString Value(const UEdGraphPin* Pin, FBody& Body);
	FString Default(const UEdGraphPin* Pin);

	/** Puts the inputs of a function's node into the text that belongs to the function. */
	FString Call(const UK2Node_CallFunction* Node, FBody& Body);
	FString Gate(const UEdGraphPin* Pin);

	/** Lua for a value as Unreal writes it. */
	bool Constant(const FEdGraphPinType& Type, const FString& Text, FString& Lua) const;

	const UBlueprint& Blueprint;
	TMap<const UEdGraphNode*, int32> Numbers;
	TArray<const UEdGraphNode*> Waiting;
	TArray<FString> Variables, Functions, Events;
	TSet<FName> VariableNames;
	int32 Start = 0;
};

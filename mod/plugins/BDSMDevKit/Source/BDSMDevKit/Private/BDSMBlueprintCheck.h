#pragma once

#include "BlueprintCompilerExtension.h"
#include "BDSMBlueprintCheck.generated.h"

/** Marks the nodes that can't work in Bodycam when a Level Blueprint is compiled. */
UCLASS()
class UBDSMBlueprintCheck : public UBlueprintCompilerExtension
{
	GENERATED_BODY()

protected:
	virtual void ProcessBlueprintCompiled(const FKismetCompilerContext& Context, const FBlueprintCompiledData& Data) override;
};

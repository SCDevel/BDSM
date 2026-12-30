#pragma once

#include "Commandlets/Commandlet.h"
#include "MakeBlueprintsCommandlet.generated.h"

/** -run=MakeBlueprints   makes the levels /Game/Tests/... of /Game/Example/Example, each with a Level Blueprint. */
UCLASS()
class UMakeBlueprintsCommandlet : public UCommandlet
{
	GENERATED_BODY()

public:
	virtual int32 Main(const FString& Params) override;
};

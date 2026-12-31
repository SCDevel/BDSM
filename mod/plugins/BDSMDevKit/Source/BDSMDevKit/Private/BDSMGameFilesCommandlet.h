#pragma once

#include "Commandlets/Commandlet.h"
#include "BDSMGameFilesCommandlet.generated.h"

/** For tests: reads every mesh and material in the asset list from the installed game, and compares the meshes with the list. */
UCLASS()
class UBDSMGameFilesCommandlet : public UCommandlet
{
	GENERATED_BODY()

public:
	virtual int32 Main(const FString& Params) override;
};

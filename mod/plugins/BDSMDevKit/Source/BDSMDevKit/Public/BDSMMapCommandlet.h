#pragma once

#include "Commandlets/Commandlet.h"
#include "BDSMMapCommandlet.generated.h"

/** -run=BDSMMap -Map=/Game/Folder/Level [-Mod=<folder>]   checks a level, and exports it if there is a folder. See export.sh. */
UCLASS()
class UBDSMMapCommandlet : public UCommandlet
{
	GENERATED_BODY()

public:
	UBDSMMapCommandlet();
	virtual int32 Main(const FString& Params) override;
};

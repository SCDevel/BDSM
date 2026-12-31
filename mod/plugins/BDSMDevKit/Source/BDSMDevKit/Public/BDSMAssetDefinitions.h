#pragma once

#include "AssetDefinition.h"
#include "BDSMGameContent.h"
#include "BDSMAssetDefinitions.generated.h"

/** How the game's assets behave in the Content Browser: they can be used, but not opened or changed. */
UCLASS(Abstract)
class UBDSMGameAssetDefinition : public UAssetDefinition
{
	GENERATED_BODY()

public:
	virtual FLinearColor GetAssetColor() const override { return FLinearColor(0.55f, 0.02f, 0.02f); }
	virtual TConstArrayView<FAssetCategoryPath> GetAssetCategories() const override;
	virtual EAssetCommandResult OpenAssets(const FAssetOpenArgs& Arguments) const override { return EAssetCommandResult::Handled; }
	virtual FAssetSupportResponse CanRename(const FAssetData& Asset) const override { return FAssetSupportResponse::NotSupported(); }
	virtual FAssetSupportResponse CanDuplicate(const FAssetData& Asset) const override { return FAssetSupportResponse::NotSupported(); }
	virtual FAssetSupportResponse CanLocalize(const FAssetData& Asset) const override { return FAssetSupportResponse::NotSupported(); }
};

UCLASS()
class UBDSMGameMeshDefinition : public UBDSMGameAssetDefinition
{
	GENERATED_BODY()

public:
	virtual FText GetAssetDisplayName() const override { return NSLOCTEXT("BDSMDevKit", "MeshType", "Bodycam Mesh"); }
	virtual TSoftClassPtr<UObject> GetAssetClass() const override { return UBDSMGameMesh::StaticClass(); }
};

UCLASS()
class UBDSMGameMaterialDefinition : public UBDSMGameAssetDefinition
{
	GENERATED_BODY()

public:
	virtual FText GetAssetDisplayName() const override { return NSLOCTEXT("BDSMDevKit", "MaterialType", "Bodycam Material"); }
	virtual TSoftClassPtr<UObject> GetAssetClass() const override { return UBDSMGameMaterial::StaticClass(); }
};

UCLASS()
class UBDSMGameSoundDefinition : public UBDSMGameAssetDefinition
{
	GENERATED_BODY()

public:
	virtual FText GetAssetDisplayName() const override { return NSLOCTEXT("BDSMDevKit", "SoundType", "Bodycam Sound"); }
	virtual TSoftClassPtr<UObject> GetAssetClass() const override { return UBDSMGameSound::StaticClass(); }
	virtual EAssetCommandResult OpenAssets(const FAssetOpenArgs& Arguments) const override;
	virtual bool GetThumbnailActionOverlay(const FAssetData& Asset, FAssetActionThumbnailOverlayInfo& Overlay) const override;
};

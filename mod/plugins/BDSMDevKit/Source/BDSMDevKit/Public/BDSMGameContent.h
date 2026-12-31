#pragma once

#include "ActorFactories/ActorFactory.h"
#include "CoreMinimal.h"
#include "Materials/MaterialInstanceConstant.h"
#include "ThumbnailRendering/ThumbnailRenderer.h"
#include "BDSMGameContent.generated.h"

/** One of Bodycam's own meshes in the Content Browser. Only a name and a size: the mesh itself is read from the installed game, and never saved. */
UCLASS(NotBlueprintable, meta = (DisplayName = "Bodycam Mesh"))
class BDSMDEVKIT_API UBDSMGameMesh : public UObject
{
	GENERATED_BODY()

public:
	/** Its path in the game, such as /Game/Folder/SM_Chair */
	UPROPERTY(VisibleAnywhere, BlueprintReadOnly, AssetRegistrySearchable, Category = "BDSM")
	FString Path;

	UPROPERTY(VisibleAnywhere, BlueprintReadOnly, AssetRegistrySearchable, Category = "BDSM")
	FVector Size = FVector::ZeroVector;

	UPROPERTY(VisibleAnywhere, BlueprintReadOnly, AssetRegistrySearchable, Category = "BDSM")
	int32 Triangles = 0;

	/** Whether it has a collision */
	UPROPERTY(VisibleAnywhere, BlueprintReadOnly, AssetRegistrySearchable, Category = "BDSM")
	bool bSolid = false;
};

/** One of Bodycam's own materials. Shows its main textures or its preview in the editor, and the real material in the game. */
UCLASS(NotBlueprintable, meta = (DisplayName = "Bodycam Material"))
class BDSMDEVKIT_API UBDSMGameMaterial : public UMaterialInstanceConstant
{
	GENERATED_BODY()

public:
	/** Its path in the game */
	UPROPERTY(VisibleAnywhere, BlueprintReadOnly, AssetRegistrySearchable, Category = "BDSM")
	FString Path;
};

/** One of Bodycam's own sounds. Double-click it to listen to it, and choose it in the nodes Play Sound For All and Play Sound At Marker. */
UCLASS(NotBlueprintable, meta = (DisplayName = "Bodycam Sound"))
class BDSMDEVKIT_API UBDSMGameSound : public UObject
{
	GENERATED_BODY()

public:
	/** Its path in the game */
	UPROPERTY(VisibleAnywhere, BlueprintReadOnly, AssetRegistrySearchable, Category = "BDSM")
	FString Path;

	/** How long it is */
	UPROPERTY(VisibleAnywhere, BlueprintReadOnly, AssetRegistrySearchable, Category = "BDSM")
	float Seconds = 0;

	/** Whether it plays until it is stopped */
	UPROPERTY(VisibleAnywhere, BlueprintReadOnly, AssetRegistrySearchable, Category = "BDSM")
	bool bLoops = false;
};

/** Draws the pictures that the DEVKIT page in the game made. */
UCLASS()
class UBDSMThumbnailRenderer : public UThumbnailRenderer
{
	GENERATED_BODY()

public:
	virtual bool CanVisualizeAsset(UObject* Object) override;
	virtual void GetThumbnailSize(UObject* Object, float Zoom, uint32& OutWidth, uint32& OutHeight) const override;
	virtual void Draw(UObject* Object, int32 X, int32 Y, uint32 Width, uint32 Height, FRenderTarget* Target, FCanvas* Canvas, bool bAdditionalViewFamily) override;
	// The other modes keep a picture that is saved with the asset. These have none, and would lose theirs when Unreal asks again.
	virtual EThumbnailRenderFrequency GetThumbnailRenderFrequency(UObject* Object) const override { return EThumbnailRenderFrequency::Realtime; }
};

/** Makes a BDSM Game Asset out of a Bodycam mesh that is dragged into a level. */
UCLASS()
class UBDSMGameMeshFactory : public UActorFactory
{
	GENERATED_BODY()

public:
	UBDSMGameMeshFactory();
	virtual bool CanCreateActorFrom(const FAssetData& Asset, FText& Problem) override;
	virtual void PostSpawnActor(UObject* Asset, AActor* Actor) override;
	virtual UObject* GetAssetFromActorInstance(AActor* Actor) override;
	virtual FQuat AlignObjectToSurfaceNormal(const FVector& Normal, const FQuat& Rotation) const override { return Rotation; }
};

/** The folder "Bodycam" in the Content Browser. Its contents only exist in memory, and are made from the asset list. */
class BDSMDEVKIT_API FBDSMGameContent
{
public:
	static void Start();
	static void Stop();

	/** Reads the asset list, and adds what is new. */
	static void Refresh();

	static UBDSMGameMesh* FindMesh(const FString& Path);

	static UBDSMGameMaterial* FindMaterial(const FString& Path);
	/** Makes the asset for a material that the list doesn't have. The Content Browser doesn't show it. */
	static UBDSMGameMaterial* AddMaterial(const FString& Path);

	/** The material of the game that this one is or is made from; nullptr if none. */
	static const UBDSMGameMaterial* FindGameMaterial(const class UMaterialInterface* Material);

	/** Replaces the pictures of the game's materials with a plain colour while it exists, so they don't end up in an exported map. */
	struct FPlain
	{
		explicit FPlain(const TArray<UBDSMGameMaterial*>& Materials);
		~FPlain();
		TArray<UBDSMGameMaterial*> Changed;
		TArray<UMaterialInterface*> Before;
	};

	/** The picture of an asset; nullptr if there is none. */
	static class UTexture2D* GetPreview(const FString& Path);

	/** Whether the picture can be put around a box. */
	static bool HasPreviewBox(const FString& Path);

	/** A box of 1 m that shows a mesh from three sides, and the material for its picture. */
	static class UStaticMesh* GetPreviewBox();
	static class UMaterialInterface* GetPreviewMaterial();
};

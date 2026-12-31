#pragma once

#include "CoreMinimal.h"

class UAnimSequence;
class UBDSMGameMaterial;
class USkeletalMesh;
class UStaticMesh;
class UTexture2D;

struct FBDSMTextureUse
{
	FString Path;
	int32 Parent = 0; // 0 if the material itself chose it, 1 if its parent did, and so on
};

/** What the editor can show of one of the game's materials: its values, but not how its shader uses them. */
struct FBDSMSurface
{
	TMap<FString, FBDSMTextureUse> Textures; // by the names of the parameters
	TMap<FString, float> Numbers;
	TMap<FString, FLinearColor> Colours;
	TArray<FString> Parents; // from the material itself up
	int32 Blend = 0; // EBlendMode
	bool bTwoSided = false;
};

/** How the editor shows a material: near to the game, but without the shader's extras such as dirt and layers. */
struct FBDSMLook
{
	enum EKind { Solid, CutOut, Glass, Count };
	EKind Kind = Solid;
	UTexture2D* Colour = nullptr;
	UTexture2D* Normal = nullptr;
	UTexture2D* Mask = nullptr; // for CutOut; without it, the colour's alpha counts
	FLinearColor Tint = FLinearColor::White;
	FVector2f Tiling = FVector2f(1);
};

/** The game's meshes, characters, animations and textures for the views of Unreal, from the installed game. They only exist in memory. */
namespace BDSMGameModels
{
	/** The mesh, or nullptr if it is not read yet or can't be. It is read soon after it was asked for. */
	UStaticMesh* Get(const FString& Path);

	/** The same for a character or another animated mesh, and for an animation. */
	USkeletalMesh* GetCharacter(const FString& Path);
	UAnimSequence* GetAnimation(const FString& Path);

	/** Reads what was asked for, for a short time. Returns the paths of what is new. */
	TArray<FString> ReadNext(double Seconds);

	/** Reads it now. */
	UStaticMesh* ReadMesh(const FString& Path);
	USkeletalMesh* ReadCharacter(const FString& Path);
	UAnimSequence* ReadAnimation(const FString& Path);
	bool ReadSurface(const FString& Path, FBDSMSurface& Surface);
	UTexture2D* ReadTexture(const FString& Path);

	/** The look of a material, with its textures. False if no colour is known. */
	bool GetLook(const FString& Path, FBDSMLook& Look);

	void Close();
}

#pragma once

#include "CoreMinimal.h"
#include "IO/IoChunkId.h"
#include "IO/IoBuffer.h"

class FBulkData;

/**
 * Reads single packages out of the installed Bodycam, for the views of Unreal. The game's files are only opened for reading.
 * What was read stays in memory: nothing of it is ever saved, not in a project, a mod or anywhere else.
 */
namespace BDSMGameFiles
{
	/** The folder with the game's containers, or empty if Bodycam was not found. */
	FString GetFolder();

	/** Whether the game's files can be read. The first call opens them. */
	bool CanRead();

	/** Which object to use for an asset that the package refers to, such as a material; Wanted is the class that fits there. */
	using FResolve = TFunctionRef<UObject*(const FString& Path, const UClass* Wanted)>;

	/** Where a part of a package is that is stored by itself. */
	struct FPart
	{
		FIoChunkId Chunk;
		int64 Offset = 0, Size = 0;
	};

	struct FOptions
	{
		/** Only the properties of the main object, without what follows them, such as shaders. */
		bool bOnlyProperties = false;
		/** Reads more of the main object after the properties. */
		TFunction<void(UObject*, FArchive&)> After;
		/** Leaves out larger parts that are stored by themselves, such as the largest sizes of a texture. */
		int64 LargestBulk = MAX_int64;
		/** Tells where the parts are that were left out. */
		TMap<const FBulkData*, FPart>* LeftOut = nullptr;
	};

	/**
	 * Makes the main object of a package, which has this class or one made from it. It is not post-loaded.
	 * @param Path  as in the asset list, such as /Game/Folder/SM_Chair
	 * @return nullptr if there is none, or it can't be read
	 */
	UObject* Read(const FString& Path, const UClass* Class, FResolve Resolve, const FOptions& Options = FOptions());

	/** The class of a package's main object, the first that this project knows; nullptr if there is none. */
	const UClass* GetClass(const FString& Path);

	/** The packages that a package refers to. */
	TArray<FString> GetUsed(const FString& Path);

	template <class T> T* Read(const FString& Path, FResolve Resolve, const FOptions& Options = FOptions()) { return Cast<T>(Read(Path, T::StaticClass(), Resolve, Options)); }

	/** Reads a piece of a part that was left out. Empty if it can't be read. */
	FIoBuffer ReadPiece(const FPart& Part, int64 Offset, int64 Size);

	void Close();
}

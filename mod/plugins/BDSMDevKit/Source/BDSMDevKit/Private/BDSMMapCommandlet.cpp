#include "BDSMMapCommandlet.h"

#include "BDSMMapLibrary.h"
#include "BDSMProject.h"
#include "Editor.h"
#include "FileHelpers.h"
#include "Misc/PackageName.h"
#include "Misc/Parse.h"

DEFINE_LOG_CATEGORY_STATIC(LogBDSM, Log, All);

UBDSMMapCommandlet::UBDSMMapCommandlet()
{
	IsClient = false;
	IsServer = false;
	IsEditor = true;
	LogToConsole = true;
}

// Unreal often crashes in a normal exit if it is still compiling shaders, as it is after an export.
static int32 Exit(int32 Code)
{
	GLog->Flush();
	FPlatformMisc::RequestExitWithStatus(true, Code);
	return Code;
}

int32 UBDSMMapCommandlet::Main(const FString& Params)
{
	FString Map, Mod;
	if (!FParse::Value(*Params, TEXT("Map="), Map) || !FPackageName::DoesPackageExist(Map))
	{
		UE_LOG(LogBDSM, Error, TEXT("There is no level '%s'. Use -Map=/Game/Folder/Level"), *Map);
		return Exit(1);
	}
	if (!UEditorLoadingAndSavingUtils::LoadMap(Map))
	{
		UE_LOG(LogBDSM, Error, TEXT("The level %s can't be opened"), *Map);
		return Exit(1);
	}
	GEditor->GetEditorWorldContext().World()->UpdateWorldComponents(true, false);
	const bool bExport = FParse::Value(*Params, TEXT("Mod="), Mod) || FParse::Param(*Params, TEXT("Export"));
	TArray<FBDSMProblem> Problems;
	if (bExport) UBDSMMapLibrary::ExportMap(Mod, Problems);
	else Problems = UBDSMMapLibrary::CheckMap();
	if (FParse::Param(*Params, TEXT("Install")) && !Problems.ContainsByPredicate([](const FBDSMProblem& One) { return One.bError; }))
	{
		const FString Refused = BDSMProject::AskToInstall();
		if (!Refused.IsEmpty()) Problems.Add({ true, Refused, nullptr });
	}
	int32 Errors = 0;
	for (const FBDSMProblem& One : Problems)
	{
		const FString Text = One.Actor ? One.Actor->GetActorLabel() + TEXT(": ") + One.Text : One.Text;
		Errors += One.bError;
		// Not as Unreal's own errors, so that the result only depends on this list.
		UE_LOG(LogBDSM, Display, TEXT("%s: %s"), One.bError ? TEXT("ERROR") : TEXT("WARNING"), *Text);
	}
	UE_LOG(LogBDSM, Display, TEXT("RESULT: %s, %d errors, %d warnings"), Errors ? TEXT("failed") : bExport ? TEXT("exported") : TEXT("fine"), Errors, Problems.Num() - Errors);
	return Exit(Errors ? 1 : 0);
}

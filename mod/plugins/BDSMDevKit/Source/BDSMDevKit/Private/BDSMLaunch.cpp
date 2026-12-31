#include "BDSMLaunch.h"

#include "BDSMAssetList.h"
#include "BDSMProject.h"
#include "Containers/Ticker.h"
#include "Editor.h"
#include "HAL/PlatformProcess.h"
#include "Misc/Paths.h"

#if PLATFORM_LINUX
#include <dirent.h>
#include <fcntl.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <sys/wait.h>
#include <unistd.h>
#endif

#define LOCTEXT_NAMESPACE "BDSMDevKit"

namespace
{
	constexpr float Interval = 1; // seconds between two looks at the game

	FTSTicker::FDelegateHandle Watching;
	bool bPaused = false;

#if PLATFORM_LINUX
	pid_t Child = 0;

	/** The first line of a file in /proc or /sys, which have no size that Unreal's own functions could use. */
	FString ReadLine(const FString& File)
	{
		char Text[4096] = {};
		if (FILE* Opened = fopen(TCHAR_TO_UTF8(*File), "re"))
		{
			if (!fgets(Text, sizeof(Text), Opened)) Text[0] = 0;
			fclose(Opened);
		}
		return FString(UTF8_TO_TCHAR(Text)).TrimEnd();
	}

	TArray<FString> List(const char* Folder)
	{
		TArray<FString> Names;
		if (DIR* Opened = opendir(Folder))
		{
			while (const dirent* Entry = readdir(Opened)) Names.Add(UTF8_TO_TCHAR(Entry->d_name));
			closedir(Opened);
		}
		return Names;
	}

	/** By the first part of the command line, because the game changes the name of its process. */
	bool Runs(std::initializer_list<const TCHAR*> Programs)
	{
		for (const FString& Id : List("/proc"))
		{
			if (!Id.IsNumeric()) continue;
			const FString Name = FPaths::GetCleanFilename(ReadLine(TEXT("/proc") / Id / TEXT("cmdline")).Replace(TEXT("\\"), TEXT("/")));
			for (const TCHAR* Program : Programs) if (Name == Program) return true;
		}
		return false;
	}
#else
	FProcHandle Child;

	bool Runs(std::initializer_list<const TCHAR*> Programs)
	{
		for (const TCHAR* Program : Programs) if (FPlatformProcess::IsApplicationRunning(Program)) return true;
		return false;
	}
#endif

	bool GameRuns() { return Runs({ TEXT("Bodycam-Win64-Shipping.exe") }); }

	/** The game needs the graphics card. A computer froze while Unreal and the game used it at the same time. */
	void Pause(bool bPause)
	{
		if (bPause == bPaused || !GEditor) return;
		bPaused = bPause;
		const FText Reason = LOCTEXT("PausedViews", "Bodycam is running");
		if (bPause) GEditor->SetViewportsRealtimeOverride(false, Reason);
		else
		{
			GEditor->RemoveViewportsRealtimeOverride(Reason);
			GEditor->RedrawAllViewports();
		}
	}

	FString GetProgram(const FString& Folder)
	{
#if PLATFORM_LINUX
		const TCHAR* Names[] = { TEXT("run-proton.sh") };
#else
		// The packed one first, as in run-proton.sh.
		const TCHAR* Names[] = { TEXT("BDSM_PACKED.exe"), TEXT("BDSM.exe") };
#endif
		for (const TCHAR* Name : Names) if (FPaths::FileExists(Folder / Name)) return Folder / Name;
		return FString();
	}

	bool Start(const FString& Program, const FString& Id)
	{
#if PLATFORM_LINUX
		// With the environment that Unreal was started with, because it changes where programs look for libraries,
		// but without what run-proton.sh sets only for Unreal.
		TArray<char> Original;
		if (FILE* Opened = fopen("/proc/self/environ", "re"))
		{
			char Part[4096];
			while (const size_t Size = fread(Part, 1, sizeof(Part), Opened)) Original.Append(Part, Size);
			fclose(Opened);
		}
		Original.Add(0);
		TArray<char*> Environment;
		for (char* One = Original.GetData(); One < Original.GetData() + Original.Num(); One += strlen(One) + 1)
		{
			if (*One && strncmp(One, "SDL_", 4) != 0) Environment.Add(One);
		}
		Environment.Add(nullptr);
		const FTCHARToUTF8 Script(*Program), Mod(*Id);
		const char* Arguments[] = { "setsid", "--wait", "bash", Script.Get(), "--play", Mod.Get(), nullptr };
		// Not Unreal's output, which is gone when Unreal closes.
		posix_spawn_file_actions_t Files;
		posix_spawn_file_actions_init(&Files);
		posix_spawn_file_actions_addopen(&Files, 0, "/dev/null", O_RDONLY, 0);
		posix_spawn_file_actions_addopen(&Files, 1, "/dev/null", O_WRONLY, 0);
		posix_spawn_file_actions_addopen(&Files, 2, "/dev/null", O_WRONLY, 0);
		// Unreal blocks some signals, and programs would inherit that.
		posix_spawnattr_t Attributes;
		posix_spawnattr_init(&Attributes);
		sigset_t None;
		sigemptyset(&None);
		posix_spawnattr_setsigmask(&Attributes, &None);
		posix_spawnattr_setflags(&Attributes, POSIX_SPAWN_SETSIGMASK);
		const int Result = posix_spawnp(&Child, "setsid", &Files, &Attributes, const_cast<char**>(Arguments), Environment.GetData());
		posix_spawnattr_destroy(&Attributes);
		posix_spawn_file_actions_destroy(&Files);
		if (Result != 0) Child = 0;
		return Result == 0;
#else
		Child = FPlatformProcess::CreateProc(*Program, *(TEXT("--play ") + Id), true, false, false, nullptr, 0, *FPaths::GetPath(Program), nullptr);
		return Child.IsValid();
#endif
	}

	bool ChildRuns()
	{
#if PLATFORM_LINUX
		if (Child && waitpid(Child, nullptr, WNOHANG) == 0) return true;
		Child = 0;
		return false;
#else
		if (FPlatformProcess::IsProcRunning(Child)) return true;
		FPlatformProcess::CloseProc(Child);
		return false;
#endif
	}
}

FText BDSMLaunch::GetProblem()
{
	if (!BDSMProject::WasInstalled()) return LOCTEXT("LaunchNotInstalled", "Select Export And Install first");
	if (GetProgram(UBDSMSettings::GetBDSMFolder()).IsEmpty()) return LOCTEXT("LaunchNoProgram", "BDSM was not found. Set the BDSM folder in the BDSM DevKit settings");
	return FText();
}

FText BDSMLaunch::Launch(TFunction<void(bool bStarted)> Closed)
{
	const FText Problem = GetProblem();
	if (!Problem.IsEmpty()) return Problem;
	// A new version of a map is only loaded when the game starts.
	if (Watching.IsValid() || GameRuns() || Runs({ TEXT("BDSM.exe"), TEXT("BDSM_PACKED.exe") })) return LOCTEXT("LaunchRuns", "Close Bodycam first. It loads the new version of a map when it starts.");
	if (!Start(GetProgram(UBDSMSettings::GetBDSMFolder()), BDSMProject::GetId())) return LOCTEXT("LaunchFailed", "BDSM could not be started");
	UE_LOG(LogTemp, Display, TEXT("BDSM: starting the map, level %s"), BDSMProject::HasChanged() ? TEXT("changed since it was installed") : TEXT("as installed"));
	Pause(true);
	Watching = FTSTicker::GetCoreTicker().AddTicker(TEXT("BDSMLaunch"), Interval, [Closed = MoveTemp(Closed), bStarted = false](float) mutable
	{
		bStarted = bStarted || GameRuns();
		if (ChildRuns()) return true;
		Watching.Reset();
		Pause(false);
		Closed(bStarted);
		return false;
	});
	return FText();
}

double BDSMLaunch::GetFreeGraphicsMemory()
{
	double Free = -1;
#if PLATFORM_LINUX
	// Only AMD's driver tells it here. With several cards, the largest is used.
	double Largest = 0;
	for (const FString& Card : List("/sys/class/drm"))
	{
		const FString Folder = TEXT("/sys/class/drm") / Card / TEXT("device");
		const double Total = FCString::Atod(*ReadLine(Folder / TEXT("mem_info_vram_total")));
		if (Card.Contains(TEXT("-")) || Total <= Largest) continue;
		Largest = Total;
		Free = (Total - FCString::Atod(*ReadLine(Folder / TEXT("mem_info_vram_used")))) / (1024.0 * 1024 * 1024);
	}
#endif
	return Free;
}

void BDSMLaunch::Stop()
{
	// The game stays open.
	FTSTicker::RemoveTicker(Watching);
	Watching.Reset();
}

#undef LOCTEXT_NAMESPACE

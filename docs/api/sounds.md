# Sounds

## `BDSM.sound(path, options?)`

Prepares a sound file for this player. `path` comes from [`BDSM.file`](assets.md) or [`BDSM.asset`](assets.md), or is one of the [sounds of the game](#sounds-of-the-game).

| Option | | |
|---|---|---|
| `group` | which volume setting of the game counts: `"effects"`, `"interface"`, `"music"` or `"ambience"` | `"effects"` |
| `volume` | 0 to 4, on top of the player's settings. 1 is as loud as the file | `1` |
| `once` | `true` if you play it only once. Otherwise the next playback is always prepared | `false` |

Returns an object:

| | |
|---|---|
| `sound:play()` | plays it from the start |
| `sound:stop()` | stops it |
| `sound:set_volume(volume)` | counts from the next `play` |
| `sound:is_ready()` | whether it would play at once |
| `sound:remove()` | stops it and closes the file |

```lua
local horn = BDSM.sound(BDSM.file("my-mod", "files/horn.wav"), { group = "interface" })
BDSM.on_key("my-mod", "horn_key", function() horn:play() end)
```

Call it early, on the game thread. Opening the file takes a moment, and a sound that isn't ready plays as soon as it is. A sound that was prepared started within a tenth of a second in our test.

Only this player hears it, and a file has no direction. After the map changes, sounds prepare themselves again. A file that can't be played is reported in `UE4SS.log`.

## Sounds of the game

`BDSM.sound` also takes the path of one of Bodycam's own sounds, such as `"/Game/UI/Sfx/Cues/SC_Button_Back"`. The game must have it, or the call fails. BDSM DevKit lists them.

These can play at a place, and more than once at the same time:

```lua
local tail = BDSM.sound("/Game/Audio/Guns/Wav/Riffle/Tails/Clean/Bodycam_Guns_Rifle_Tails_Outside_Close_CLEAN_004_V1")
tail:play({ at = { X = 0, Y = 0, Z = 200 }, distance = 4000 })
```

| Option of `play` | | |
|---|---|---|
| `at` | where it comes from. Without it, the sound has no direction | |
| `distance` | how far it can be heard, in centimetres. It gets quieter up to there | `3000` |

`stop()` stops all that is playing of it. Some of the game's sounds never end by themselves. A new map stops them.

## Good to know

Tested with 16-bit WAV files under Proton. Other formats and Windows aren't tested. If the end of a sound is cut off, add silence to the end of the file.

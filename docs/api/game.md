# Game

## `BDSM.game()`

Tells where the player is now. Returns a table:

| | |
|---|---|
| `place` | `"start"`, `"lobby"`, `"match"`, or nil while a map is being loaded |
| `role` | `"alone"`, `"host"` or `"guest"` |
| `map` | the name of the map's file, for example `TDM_Airsoft` |
| `mode` | the mode as in `bdsm host`, for example `tdm`; nil in the lobby and in unknown modes |
| `class` | the name of the game mode's class, if there is one |

```lua
local now = BDSM.game()
if now.place == "match" and now.role ~= "guest" then
    -- this player hosts, or plays alone
end
```

## `BDSM.on_arrive(run)`

Calls `run(now)` each time a map was loaded and the player is there. `now` is what `BDSM.game()` returns.

```lua
BDSM.on_arrive(function(now)
    if now.mode == "zb" then BDSM.message("Survive!") end
end)
```

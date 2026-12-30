# Players

## `BDSM.players()`

Returns a list of the people in the game, without bots. Each has:

- `name`: nil if the game doesn't know it
- `controller`: the `PlayerController`. Only the host has those of others
- `own`: true for the player at this computer

```lua
for _, player in ipairs(BDSM.players()) do
    if not player.own then BDSM.message("Welcome!", player.controller) end
end
```

## `BDSM.on_players(run)`

Calls `run(event, name)` when somebody else joins or leaves, while this player hosts or is a guest. `event` is `"joined"` or `"left"`; `name` can be nil. Those who were there first are not announced. `run` gets a third value, `change`: for `"joined"`, `change.player` is the player as in `BDSM.players()`.

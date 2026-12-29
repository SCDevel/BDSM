# Installed mods

What BDSM read from every installed mod's `mod.toml`. Mods can only read this. Installing mods and turning them on is up to the player.

## `BDSM.mods()`

Returns a list. Each mod has:

| | |
|---|---|
| `id`, `name`, `version` | as in `mod.toml` |
| `running` | whether it runs now, including after a successful [start from the MODS page](start.md) |
| `status` | the saved choice for the next start, `"on"`, `"off"` or `"new"` |
| `required` | whether everyone in a game needs it |
| `modes`, `needs` | lists, as in `mod.toml` |
| `hash` | identifies the mod's files |
| `installed` | only after the mod was replaced: the `version` and `hash` that run from the next start |

## `BDSM.mod(id)`

Returns one of these mods, or nil if it isn't installed.

```lua
local zombies = BDSM.mod("zombies_extended")
if zombies and zombies.running then
    -- work together with it
end
```

## `BDSM.mods_text(mode?)`

Returns the mods that everyone in a game with this player needs, as a text for another player. With `mode`, only those that count in this mode. The text is empty if there are none.

## `BDSM.compare_mods(text, mode?)`

Compares this player's mods with another player's `mods_text`. Returns a list of differences, each with `id`, `name`, `kind` and `text`. It is empty if everything matches. For something that isn't such a text, it returns nil.

| `kind` | |
|---|---|
| `missing` | this player doesn't have the mod |
| `version`, `files` | the other player has another version, or other files |
| `off` | only the other player uses it |
| `extra` | only this player uses it |
| `blocked` | turned on, but something it needs is missing |
| `restart` | matches from the next start on |

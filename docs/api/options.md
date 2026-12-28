# Options

The options that your mod declares in [mod.toml](../modding/mod-toml.md).

## `BDSM.options(id, changed?)`

Returns a table with the value of each option. The table follows changes that the player makes while playing.

- `id`: the ID of your mod
- `changed(key, value)`: optional; called on the game thread after each change

```lua
local options = BDSM.options("my-mod", function(key, value)
    print(key .. " is now " .. tostring(value) .. "\n")
end)
print("speed: " .. options.speed .. "\n")
```

## `BDSM.host_options(id, changed?)`

Like `options`, but in somebody else's game the host's values count. When the player leaves, their own values are back. `changed` is called for that too.

Options with `personal = true` in `mod.toml`, and keys, always stay the player's own.

Returns two things: the table, and a function that tells whether the host's values are known. Until they arrive, which takes a moment after joining, the table has the player's own values:

```lua
local options, arrived = BDSM.host_options("my-mod")

if guest and not arrived() then return end -- wait for the host
```

`arrived()` is always false for the host.

BDSM sends the values when somebody joins and after every change. A guest checks them like values from the menu, so they always fit `mod.toml`. The host needs your mod too, and must have it running.

## `BDSM.set_option(id, key, value)`

Changes an option as if the player did it in the menu: it is checked and saved, and `changed` is called. Not for keys. An impossible value is an error.

```lua
BDSM.set_option("my-mod", "speed", 0.5)
```

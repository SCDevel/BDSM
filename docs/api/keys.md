# Keys

Let players choose their keys with options of `type = "key"` in [mod.toml](../modding/mod-toml.md).

## `BDSM.on_key(id, key, run)`

- `id`: the ID of your mod
- `key`: the key of the option
- `run()`: called on the game thread whenever the player presses the key

```toml
[options.wave_key]
name = "Wave"
type = "key"
default = "G"
```

```lua
BDSM.on_key("my-mod", "wave_key", function()
    print("wave\n")
end)
```

It follows changes made in the menu. A key without Ctrl, Shift or Alt also counts while those are held, for example while running. A combination such as `CONTROL+G` only counts with exactly those keys.

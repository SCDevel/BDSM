# Calls between mods

Lets mods on the same computer work together. For copies of your mod in the games of other players, use [`send`](player-messages.md).

## `BDSM.offer(id, name, run)`

- `id`: the ID of your mod
- `name`: what other mods ask for
- `run(value)`: called on the game thread for each question. What it returns is the answer.

```lua
BDSM.offer("my-shop", "price", function(item)
    return prices[item]
end)
```

## `BDSM.ask(id, name, value?, done?)`

- `id`: the ID of the other mod
- `name`: what it offers
- `value`: is passed to the other mod
- `done(answer, problem)`: called later on the game thread. `problem` is nil, or a text that says why there is no answer.

```lua
BDSM.ask("my-shop", "price", "helmet", function(price, problem)
    if problem then return print("[my-mod] " .. problem .. "\n") end
    print("[my-mod] a helmet costs " .. tostring(price) .. "\n")
end)
```

Values and answers are texts, numbers, true, false, or tables of these. An answer takes up to half a second. After 5 seconds without one, the question is withdrawn and `problem` is set. It is also set if the other mod isn't installed or running, or its function fails.

If your mod can't work without the other one, add it to `needs` in [mod.toml](../modding/mod-toml.md).

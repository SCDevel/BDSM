# Messages between players' mods

Your mod can send texts to its copies in the games of the other players: from the host to the guests, and from a guest to the host. They use the game's own connection, so this works in every game that players joined through BDSM. To show a text to a player, use [`BDSM.message`](messages.md) instead.

**The texts come from other computers.** Check what you receive, and never run it as code.

## `BDSM.on_receive(id, run)`

Calls `run(text, player)` for each text. For the host, `player` is the `PlayerController` of the sender. For guests it is nil, because only the host can send them something.

## `BDSM.send(id, text, player?)`

- `id`: the ID of your mod
- `text`: up to 4096 bytes
- `player`: only for the host; the `PlayerController` of the one guest who should get it. Without it, all guests get the text

Returns false if there is nobody to send it to. The host only accepts texts from guests who were let in, which takes a few seconds after joining.

```lua
BDSM.on_receive("my-mod", function(text, player)
    local wave = tonumber(text:match("^wave (%d+)$"))
    if wave and not player then BDSM.message("Wave " .. wave) end
end)

BDSM.send("my-mod", "wave 3")
```

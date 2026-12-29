# Use prompts

## `BDSM.prompt(actor, options)`

Lets the player use something in the world with the game's own interaction key. The game shows its usual frame and your text.

- `actor`: what the prompt belongs to. The prompt moves with it, and goes away with it.
- `options.text`: what the key does, for example `"OPEN"`
- `options.on_use(prompt)`: called on the game thread when the player uses it
- `options.place`: where the prompt is, in centimetres as seen from the actor: `{ X = 0, Y = 0, Z = 100 }`. The actor's own position if left out.
- `options.size`: radius in centimetres, 30 if left out

Returns an object:

| | |
|---|---|
| `prompt:close()` | the player can't use it for now |
| `prompt:open()` | the player can use it again |
| `prompt:set_text(text)` | changes the text |
| `prompt:remove()` | takes it away for good |

```lua
BDSM.prompt(door, {
    text = "OPEN",
    place = { X = 0, Y = 40, Z = 100 },
    on_use = function(prompt)
        prompt:close()
        open_door()
    end,
})
```

Call it on the game thread. The game offers a prompt from about 2 metres away if the player looks towards it. Walls in between don't matter.

Only this player sees the prompt, and only this player's copy of your mod knows about the use. In a game with others, each copy makes its own prompts and [sends](player-messages.md) uses to the host, who decides.

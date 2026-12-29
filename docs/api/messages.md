# Messages

## `BDSM.message(text, player?, seconds?)`

Shows a text at the top of the screen for a few seconds.

- `text`: one line; line breaks become spaces
- `player`: optional, the `PlayerController` of another player who should see it instead. Only the host can do that. The other player needs BDSM, but not your mod. They see at most 300 bytes
- `seconds`: how long, 3 if left out. Not for other players

```lua
BDSM.message("Round 5!")
BDSM.message("You found ammo.", pawn:GetController())
```

If `player` is the one at this computer, the text is shown here.

To send something to your mod in the game of another player, see [Messages between players' mods](player-messages.md).

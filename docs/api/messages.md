# Messages

## `BDSM.message(text, player?)`

Shows a text at the top of the screen for a few seconds.

- `text`: one line; line breaks become spaces
- `player`: optional, the `PlayerController` of another player who should see it instead. Only the host can do that. The other player needs BDSM, but not your mod. They see at most 300 bytes

```lua
BDSM.message("Round 5!")
BDSM.message("You found ammo.", pawn:GetController())
```

If `player` is the one at this computer, the text is shown here.

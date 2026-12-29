# Notices

## `BDSM.notice(text, style?)`

Shows a text on this player's screen in a style of your own. For short messages in BDSM's style, or for another player, use [`message`](messages.md).

Everything in `style` can be left out:

| | | |
|---|---|---|
| `place` | `"top"`, `"middle"` or `"bottom"` | `"bottom"` |
| `colour` | `"#RRGGBB"` | `"#FFFFFF"` |
| `size` | 6 to 100 | `24` |
| `seconds` | how long, 0.1 to 60 | `4` |
| `fade` | seconds to appear and to disappear | `0.3` |

Returns an object with `set_text(text)` and `remove()`.

```lua
BDSM.notice("POWER RESTORED", { colour = "#0FF50C", size = 30 })
```

Call it on the game thread. There has to be a player, so it fails in the main part of `main.lua`. A new notice of your mod replaces the one at the same place. When the map changes, notices are gone.

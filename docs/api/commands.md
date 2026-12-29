# Commands

## `BDSM.command(name, usage, run)`

Adds the console command `bdsm <name>`.

- `name`: one word, in lower case. BDSM's own commands come first, see `bdsm help`
- `usage`: explains it in `bdsm help` and under ABOUT
- `run(...)`: called on the game thread, with the words after the name as texts

```lua
BDSM.command("greet", "bdsm greet <name>    say hello", function(name)
    BDSM.message("Hello " .. (name or "you") .. "!")
end)
```

## `BDSM.reply(text)`

Writes a line to the console, and to the log. Use it in a command for what belongs to the console, and `BDSM.message` for what the player should see while playing.

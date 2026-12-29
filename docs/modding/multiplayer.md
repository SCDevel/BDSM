# Mods in games with others

## Who needs the mod

With `side = "required"`, everyone in a game needs the mod, in the same version, with the same files, and turned on. BDSM checks this when somebody joins through Steam, and offers the host's mods to friends who don't have them. It is not checked for games joined by address.

With `side = "client"`, nobody else has to have it.

With `modes`, a required mod only counts in games of these modes. Players can join any other mode without it. BDSM still starts the mod in every mode, so check the mode yourself if the mod should do nothing elsewhere. To join a party in the lobby, everyone needs the same mods, because any mode can follow.

## Whose settings count

Usually the host decides, so that everyone plays by the same rules. Use [`BDSM.host_options`](../api/options.md) for that: a guest gets the host's values instead of their own. Options with `personal = true` stay each player's own, for example what is shown on the screen.

## Who runs what

Your mod runs on every computer that has it. In Unreal, most of the game's rules run only on the host's computer. To find out where you are, use [`BDSM.game`](../api/game.md):

```lua
if BDSM.game().role ~= "guest" then
    -- this player hosts, or plays alone
end
```

## Telling other players something

The host can show a text to any player with [`BDSM.message`](../api/messages.md). Copies of your mod can talk to each other with [`BDSM.send`](../api/player-messages.md).

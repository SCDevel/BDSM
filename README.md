# BDSM

**BoDycam Scripting/Multiplayer** starts Bodycam in an isolated environment for modding, with [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) for mods and private games between players.

**In development; there is no release yet.** Launching and direct IP games work. The mod menu, settings and updates are being built.

- Anti-cheat is off, and the official servers are always unreachable. You can't use BDSM for official matchmaking.
- Your game files are never changed, and your normal saves are only copied.
- Bodycam's licence agreement forbids unauthorised mods and allows bans. Use BDSM at your own risk.

## Building

Needs Rust, [cargo-xwin](https://github.com/rust-cross/cargo-xwin), Wine and Lua on Linux.

```
scripts/check.sh    # lints and tests
scripts/dist.sh     # builds dist/BDSM/
```

BDSM is not affiliated with Bodycam's developers. MIT licence, see [LICENSE](LICENSE).

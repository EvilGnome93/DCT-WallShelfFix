# DCT-WallShelfFix: cables straight through walls for DataCenter Tycoon

Cables and pipes on a **wall cable shelf** now go straight through a wall at shelf height. Normally the game drops them
to the floor, takes them through the wall at the bottom and brings them back up on the other side.

| Without the mod | With the mod |
|---|---|
| ![Cables leave the shelf, go through the wall at the floor and climb back up](images/before.jpg) | ![Cables stay on the shelf and go straight through the wall, each through its own small hole](images/after.jpg) |

> Tested in co-op. Back up your saves before trying the mod, and please report problems in
> [Issues](https://github.com/EvilGnome93/DCT-WallShelfFix/issues).

## What it does

- Works for network, power, water and drain lines, on high and low wall shelves.
- Every shelf level gets its own small hole in the wall, sized to the bundle that goes through it.
- Cables you already have are fixed when you load your save. New cables are fixed within about a second.
- **Shelf ON**, auto route and moving corners in the cable tool also go through the wall.
- Cables that pass a wall on the floor stay as they are.

![A bundle of network cables and pipes going through a wall](images/bundle.jpg)

You don't have to do anything: put a wall shelf on both sides of the wall, at the same height and up to the wall.

## Requirements

- DataCenter Tycoon (Steam, Windows)
- [UE4SS](https://github.com/UE4SS-RE/RE-UE4SS) 4.0.0
- [DCT ModKit](https://github.com/MajinBarx/DCTModKit) 0.8.0 or newer
- Co-op: the host needs this mod, because the host's game plans the cables. Players without it should see the game's own
  tall openings instead of the small holes.

## Installing

The easy way: install **Wall Shelf Fix** with the [ModRack Launcher](https://github.com/ModworksDCT/DCT-Launcher) (before: DCT Launcher).
It also installs UE4SS and the DCT ModKit, and keeps the mod up to date.

By hand: download `WallShelfFix-v<version>.zip` from [Releases](https://github.com/EvilGnome93/DCT-WallShelfFix/releases) and
unpack it so you get `DataCenter Tycoon\DCTMods\WallShelfFix\mod.json`. Start the game and load a save. The mod starts about 10 seconds after
loading.

Back up your saves first, as with any mod: `%LOCALAPPDATA%\AITycoon\Saved\SaveGames`.

## Good to know

- After you build, move or sell something, the game draws its walls again. You may see a tall opening for up to a
  second before it becomes a small hole.
- Walls stay solid: you can't walk through them.
- Only walls the game itself lets cables through (up to 17 cm thick) count.
- Works upstairs with [Second Floor](https://github.com/TheBeepBoop/DCT-Second-Floor) too, on walls you build there. Wall
  shelves can only be placed upstairs once Second Floor has a fix for it (offered to its maker): the game hangs them at
  fixed heights above the ground floor.

## Settings

The [ModRack Launcher](https://github.com/ModworksDCT/DCT-Launcher) shows a settings window for this mod. Without the
launcher, edit `config.json` in the mod folder. Restart the game after changing it.

| Setting | Default | |
|---|---|---|
| `enabled` | `true` | `false` switches the mod off |

## Problems?

The game's log: `DataCenter Tycoon\AITycoon\Binaries\Win64\ue4ss\UE4SS.log`, lines with `[WallShelfFix]`.

## Removing

Delete the `WallShelfFix` folder. Your saves still load, and cables that go through a wall stay there and stay connected.
You then see the game's own tall opening, from the floor up to the cable. When you change such a cable later, the game
may plan it the old way again.

## License

[MIT](LICENSE). This mod only uses the DCT ModKit API; it adds no game assets and changes no game files.

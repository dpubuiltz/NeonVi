# Silvex M1

Makes [Silvex](https://github.com/zidhuship/silvex) faster on Macs whose chip has no hardware mesh shaders and no ray tracing: M1 and M2, with Pro, Max and Ultra. The picture stays as Silvex makes it.

Base: Silvex Engine 1.3-29 from Silvex 2.5.0. Tested on one Mac only, a MacBook Pro 14" with M1 Pro (14 GPU cores, 16 GB) and macOS 27.2.1. Nobody has tried it on an M2 yet.

## What it brings

The same save, standing at the same spot, 960x544 scaled to 1080p:

| Version | Real frames a second | GPU time a frame |
|---|---|---|
| Silvex 2.5.0 | 12.0 | 83 ms |
| with the first M1 shapes part | 13.8 | 71 ms |
| with everything in `main` | 15.4 | 64 ms |

With 3x, 45 pictures a second reach the screen there instead of 31, because finished pictures are no longer thrown away. Driving is harder: about 12 real frames on average in a ten minute drive with mods, and 13 to 14 while the Mac is still cool.

## What is in here

| Folder | Content |
|---|---|
| `engine/` | the complete engine source. The first commit is the untouched Silvex engine, the second one is our work, so the difference between them shows exactly what we changed |
| `launchers/` | the start files: without mods, with mods, and the one that prepares the shapes |
| `settings/` | the classic key layout and the settings of the mod loader |
| `silvex-2.5.0/` | the start scripts of Silvex 2.5.0, which the launchers use |
| `docs/` | every switch, what we found out, how to build, the plan for the public version |

The branch `next` has the newest work: less load on the processor and a choice of how in-between pictures are made. It ran without errors in short test runs, but nobody has played with it yet.

## What is not in here

No game files, no mods and no saves. The prepared shapes (about 2 GB) are not here either, because every Mac makes its own in about 8 minutes. Built programs are left out because they contain folder names of the Mac they were built on.

## License and credits

GPL-3.0-or-later, like Silvex. The engine is the work of the Silvex and WinMac makers, see `NOTICE`. Play only games you own.

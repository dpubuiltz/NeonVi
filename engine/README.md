# Silvex Engine

The engine of [Silvex](https://github.com/zidhuship/silvex), developed and built by [Sidharth S](https://github.com/zidhuship). It runs a supported Xbox Series game that you own on Apple Silicon Macs. All of its source code is open, under [GPL-3.0-or-later](LICENSE).

**There are no game files here.** Bring your own copy.

## What is in it

| Folder | What it does |
|---|---|
| `crates/`, `apps/` | The game loader, the console's system functions, the graphics layer and the shader translator, in Rust |
| `tools/metal/bridge/`, `tools/macos/metal-bridge.sh` | The Metal bridge: drawing, upscaling, 2x, 3x and 4x frame generation, HDR and the frame counter |
| `tools/macos/patches/` | Our set of patches for Wine |
| `tools/macos/tests/` | Tests of the bridge |

Program and variable names inside still start with `winmac`, so that existing installs, saves and settings go on working.

## Use it

Silvex installs this engine for you: open **Setup** in the app. The [Silvex guide](https://github.com/zidhuship/silvex/blob/main/docs/guide.md) explains the settings.

To build it yourself, see [DEVELOPING.md](DEVELOPING.md) and [docs/macos.md](docs/macos.md). Those pages, and others in `docs/`, were written for WinMac 0.1.19 and still use its name.

## Where it comes from

Silvex used WinMac before version 2.4. The Silvex Engine grew out of WinMac 0.1.19 and has been developed separately since. [README-WinMac-0.1.19.md](README-WinMac-0.1.19.md) is the README of that version, kept for reference.

Contains code from WinMac by sahib453 and the WinMac contributors
https://github.com/sahib453/WinMac

[NOTICE](NOTICE) has every credit and license.

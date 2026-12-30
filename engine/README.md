# Silvex Engine

The engine of [Silvex](https://github.com/zidhuship/silvex), developed and built by [@zidhuxdev](https://github.com/zidhuxdev). It runs a supported console game that you own on Apple Silicon Macs. All of its source code is open, under [GPL-3.0-or-later](LICENSE).

**There are no game files here.** Bring your own copy.

## What is in it

| Folder | What it does |
|---|---|
| `crates/`, `apps/` | The game loader, the console's system functions, the graphics layer and the shader translator, in Rust |
| `tools/metal/bridge/`, `tools/macos/metal-bridge.sh` | The Metal bridge: drawing, upscaling, 2x, 3x and 4x frame generation, HDR and the frame counter |
| `tools/macos/patches/` | Our set of patches for Wine |
| `tools/macos/tests/` | Tests of the bridge |

## Use it

Silvex installs this engine for you: open **Setup** in the app. The [Silvex guide](https://github.com/zidhuship/silvex/blob/main/docs/guide.md) explains the settings.

To build it yourself, see [DEVELOPING.md](DEVELOPING.md) and [docs/macos.md](docs/macos.md). Some pages in `docs/` are older and use earlier names.

## License

[GPL-3.0-or-later](LICENSE), without warranty. [NOTICE](NOTICE) has the history and all credits.

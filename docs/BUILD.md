# Building

You need Apple's command line tools, Rust 1.98.1 with the target `x86_64-pc-windows-gnullvm`, and llvm-mingw 20261202 (ucrt, macOS universal). `LLVM` stands for the `bin` folder of llvm-mingw.

```bash
cd engine
PATH="$LLVM:$PATH" cargo build --locked --release -p winmac --target x86_64-pc-windows-gnullvm
sh tools/macos/metal-bridge.sh out "$LLVM/x86_64-w64-mingw32-clang"
```

The launchers expect this layout, for example in `~/Games/Silvex M1 test`:

- the files from `launchers/`
- `Engines/Smooth` and `Engines/Smooth-mods`: copies of `~/Library/Application Support/Silvex/Engines/WinMac-1.3` from Silvex 2.5.0
- `Logs/` and `MetalCache-Smooth/`

Into each engine copy go `winmac.exe` (`target/x86_64-pc-windows-gnullvm/release/`), the four files from `out` (`target/metal/`, same subfolders) and `tools/macos/prewarm-metal.sh`. Then run "Prepare Silvex M1 shapes.command" once.

The launchers start `/Applications/Silvex.app/Contents/Resources/Play Silvex.command` of version 2.5.0. They have not been tried with Silvex 3.0.0.

Before programs are published, they have to be built with neutral folder names (`--remap-path-prefix` for Rust, `-ffile-prefix-map` for the bridge).

<p align="center"><img src="docs/logo.png" width="140" alt="NeonVi logo: a white star with a pink glow"></p>
<h1 align="center">NeonVi</h1>
<p align="center"><b>Play your game on your Mac.</b> Tuned for M1 and M2, with a mode for every Apple chip.</p>
<p align="center"><img src="docs/city.png" alt="The NeonVi city at night"></p>

NeonVi is a launcher with its own graphics engine for Macs with Apple chips. You bring a game you own, and NeonVi sets it up, prepares the graphics and starts it. It is built on [Silvex](https://github.com/zidhuship/silvex) 3.0.0.

## What NeonVi adds

- **A mode for M1 and M2.** Its own options for resolution, picture, frames, world and light, and a faster way to draw shapes on these chips.
- **Steadier starts.** Preparing the graphics notices when it hangs and starts itself again. A setting made for M5 stays off on older chips, where it could freeze the picture right at the start.
- **Chip signs on every mode.** You see at once which one suits your Mac.
- **An honest FPS counter.** It shows the frames you see and, next to them, the real ones the game draws.
- **A look of its own.** Black and neon, a living city at night, and five looks that change by themselves.
- **Updates inside the app,** with notes on what changed.
- **To try out:** 1440p and HDR.

Mods, saves, controls and everything else from Silvex are there too.

![The modes in NeonVi](docs/modes.png)

## Speed

Measured on a MacBook Pro with M1 Pro (14 GPU cores) and 16 GB, on macOS 27.2.1, in the city at night. Mode "M1 and M2" at 1080p with 3x:

| | Real frames per second |
|---|---|
| Without mods | 13 to 14 |
| With ViceMenu and Superman | about 12 |

With 3x, NeonVi shows two made frames after each real one, so you see about 40 to 44 without mods. That looks smoother, but the controls don't react faster. Two of six test starts were slower, with 8 to 9 real frames.

## What you need

- A Mac with an Apple chip and macOS 26.4 or newer. 16 GB of memory is best.
- A game you own. NeonVi comes without games and never changes your files.

So far it has only been tested on the Mac above. If you have another one, please tell us under Issues how it runs.

## Install

1. Download `NeonVi.dmg` under Releases and drag NeonVi into Applications.
2. Open it. If macOS blocks it the first time, go to System Settings, Privacy & Security, and choose Open Anyway. NeonVi isn't registered with Apple, because that costs a yearly fee.
3. Follow the setup and choose your game.

The first start prepares all the graphics and can take more than 20 minutes, so keep your Mac plugged in. After that it starts much faster.

## Good to know

- 1440p can freeze the game on Macs with 16 GB, because the graphics memory is full there. Stay at 1080p.
- HDR is new and still needs work.
- Long, fast rides heat up the Mac, and then it slows down for a while.

## Thanks and license

NeonVi is built on Silvex by zidhuship and everyone who worked on it, and on Wine and other open projects. Their licenses are inside the app. NeonVi is free software under GPL-3.0-or-later, like Silvex, and its full source is in this repository.

NeonVi is an independent project. It has no connection to any game maker, to Apple or to the makers of Silvex.

Made by GanZero.

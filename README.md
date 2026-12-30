<p align="center"><img src="docs/banner.png" alt="NeonVi: a neon city at night, and the name with a white star"></p>
<p align="center">
  <a href="../../releases/latest"><img src="https://img.shields.io/badge/Download-0.1.0-ff2e8a?style=for-the-badge&labelColor=0b0b0e" alt="Download NeonVi 0.1.0"></a>
  <img src="https://img.shields.io/badge/macOS-26.4_or_newer-ff2e8a?style=for-the-badge&labelColor=0b0b0e" alt="macOS 26.4 or newer">
  <img src="https://img.shields.io/badge/Chips-M1_to_M5-ff2e8a?style=for-the-badge&labelColor=0b0b0e" alt="Apple chips from M1 to M5">
  <img src="https://img.shields.io/badge/License-GPL--3.0-ff2e8a?style=for-the-badge&labelColor=0b0b0e" alt="License GPL-3.0">
</p>
<p align="center"><b>Tuned for M1 and M2, with a mode for every Apple chip.</b></p>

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

<table>
<tr><td><img src="docs/play.png" alt="The Play page"></td><td><img src="docs/modes.png" alt="The modes on the Graphics page"></td></tr>
<tr><td><img src="docs/setup.png" alt="The Setup page"></td><td><img src="docs/updates.png" alt="The Updates page"></td></tr>
</table>

## Which mode fits your Mac

| Your chip | Mode |
|---|---|
| M1 or M2, also Pro and Max | M1 and M2 |
| M3, M4 or M5 | Smooth 1080 |
| Newer Pro chips | Quality 1080 |
| Newer Max chips | Detail 1080 |

Automatic picks it for you. The modes for newer chips come from Silvex, and we haven't been able to test them ourselves yet.

## Speed

Measured on a MacBook Pro with M1 Pro (14 GPU cores) and 16 GB, on macOS 27.2.1, in the city at night. Mode "M1 and M2" at 1080p with 3x:

| | Real frames per second |
|---|---|
| Without mods | 13 to 14 |
| With ViceMenu and Superman | about 12 |

With 3x, NeonVi shows two made frames after each real one, so you see about 40 to 44 without mods. That looks smoother, but the controls don't react faster. Two of six test starts were slower, with 8 to 9 real frames.

## What you need

- A Mac with an Apple chip and macOS 26.4 or newer. 16 GB of memory is best.
- About 5 GB of free disk space for the engine and the prepared graphics.
- A game you own. NeonVi comes without games and never changes your files.

So far it has only been tested on the Mac above. If you have another one, please tell us under Issues how it runs.

## Install

1. Download `NeonVi.dmg` under Releases and drag NeonVi into Applications.
2. Open it. If macOS blocks it the first time, go to System Settings, Privacy & Security, and choose Open Anyway. NeonVi isn't registered with Apple, because that costs a yearly fee.
3. Follow the setup and choose your game.

The first start prepares all the graphics. On our M1 Pro that took about 20 minutes, so keep your Mac plugged in. The next start took a bit more than a minute.

## Good to know

- 1440p can freeze the game on Macs with 16 GB, because the graphics memory is full there. Stay at 1080p.
- HDR is new and still needs work.
- Long, fast rides heat up the Mac, and then it slows down for a while.

## Thanks and license

NeonVi is built on Silvex by zidhuship and everyone who worked on it, and on Wine and other open projects. Their licenses are inside the app. NeonVi is free software under GPL-3.0-or-later, like Silvex, and its full source is in this repository.

NeonVi is an independent project. It has no connection to any game maker, to Apple or to the makers of Silvex.

Made by GanZero.

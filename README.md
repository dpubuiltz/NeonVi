<p align="center"><img src="docs/banner.png" alt="NeonVi: a neon city at night, and the name with a white star"></p>
<p align="center">
  <a href="../../releases/latest/download/NeonVi.dmg"><img src="https://img.shields.io/badge/Download-0.1.0_early_version-ff2e8a?style=for-the-badge&labelColor=0b0b0e" alt="Download NeonVi 0.1.0"></a>
  <img src="https://img.shields.io/badge/macOS-26.4_or_newer-ff2e8a?style=for-the-badge&labelColor=0b0b0e" alt="macOS 26.4 or newer">
  <img src="https://img.shields.io/badge/Chips-M1_to_M5-ff2e8a?style=for-the-badge&labelColor=0b0b0e" alt="Apple chips from M1 to M5">
  <img src="https://img.shields.io/badge/License-GPL--3.0-ff2e8a?style=for-the-badge&labelColor=0b0b0e" alt="License GPL-3.0">
</p>
<p align="center"><b>Tuned for M1 and M2, with a mode for every Apple chip.</b></p>
<p align="center"><a href="#what-neonvi-adds">What it adds</a> &nbsp;★&nbsp; <a href="#which-mode-fits-your-mac">Modes</a> &nbsp;★&nbsp; <a href="#speed">Speed</a> &nbsp;★&nbsp; <a href="#install">Install</a> &nbsp;★&nbsp; <a href="#good-to-know">Good to know</a></p>

NeonVi is a launcher for Macs with Apple chips. You bring a game you own, and NeonVi sets it up, prepares the graphics and starts it. It is built on [Silvex](https://github.com/zidhuship/silvex) 3.0.0, with our own work on the graphics engine for M1 and M2.

<p align="center"><img src="docs/play.jpg" alt="The Play page of NeonVi" width="860"></p>

> [!NOTE]
> **This is an early version.** On our M1 Pro, about 1 in 12 starts hangs while the world loads, and the game then crawls. Quit and start again. We are working on a fix for the next version.

## What NeonVi adds

- **A mode for M1 and M2.** Its own options for resolution, picture, frames, world and light, and a faster way to draw shapes on these chips.
- **Calmer made frames.** Far things and the edges of the picture flicker less between the real frames.
- **Mods by drag and drop.** Drop a .zip, .7z, .rar, .dll or .asi file on the Mods page. Mods that replace the game's own files don't work.
- **Fewer freezes on older chips.** A setting made for M5 stays off there, and preparing the graphics starts itself again when it hangs.
- **Chip signs on every mode.** You see at once which one suits your Mac.
- **An honest FPS counter.** It shows the frames you see and, next to them, the real ones the game draws.
- **A look of its own.** Black and neon, a living city at night, and five looks that change by themselves.
- **Updates inside the app,** with notes on what changed.
- **To try out:** 1440p and HDR.

Mods, saves, controls and everything else from Silvex are there too.

<table>
<tr><td><img src="docs/modes.jpg" alt="The modes on the Graphics page"></td><td><img src="docs/mods.jpg" alt="The Mods page"></td></tr>
<tr><td><img src="docs/updates.jpg" alt="The Updates page"></td><td><img src="docs/sunset.jpg" alt="The Play page in the look Ocean Sunset"></td></tr>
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
| While you turn the camera quickly | 11 to 13 |

With 3x, NeonVi shows two made frames after each real one, so you see about 40 to 44 without mods. That looks smoother, but the controls don't react faster. Two of six test starts were slower, with 8 to 9 real frames.

## What you need

- A Mac with an Apple chip and macOS 26.4 or newer. 16 GB of memory is best.
- About 5 GB of free disk space for the engine and the prepared graphics.
- A game you own. NeonVi comes without games and never changes your files.

So far it has only been tested on the Mac above. If you have another one, please tell us under Issues how it runs.

## Install

1. [Download NeonVi.dmg](../../releases/latest/download/NeonVi.dmg) and drag NeonVi into Applications.
2. Open it. If macOS blocks it the first time, go to System Settings, Privacy & Security, and choose Open Anyway. NeonVi isn't registered with Apple, because that costs a yearly fee.
3. Follow the setup and choose your game.

The first start prepares all the graphics. On our M1 Pro that took about 20 minutes, so keep your Mac plugged in. The next start took a bit more than a minute.

## Good to know

- If the game crawls at a few frames right after loading, quit and start again. That is the start problem from above.
- 1440p can freeze the game on Macs with 16 GB, because the graphics memory is full there. Stay at 1080p.
- HDR is new and still needs work.
- Long, fast rides heat up the Mac, and then it slows down for a while.

## Thanks and license

NeonVi is built on [Silvex](https://github.com/zidhuship/silvex) by zidhuship and everyone who worked on it. It also uses parts of [WinMac](https://github.com/sahib453/WinMac) 0.1.22 by sahib453 and its contributors, and Wine and other open projects. Their licenses are inside the app. NeonVi is free software under GPL-3.0-or-later, like Silvex, and its full source is in this repository.

NeonVi is an independent project. It has no connection to any game maker, to Apple or to the makers of Silvex.

Made by GanZero.

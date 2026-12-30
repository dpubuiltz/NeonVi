#!/bin/zsh
# With mods: ViceMenu F3, SuperGTA M (Kerosene is in "mods off"). Silvex 2.5.0 with the M1 shapes part, its faster second version, cleaner made frames and shapes made ahead (30 Dec 2026). Same saves and same settings as in Silvex (29 Dec 2026): 960x544 to 1080p, 3x, limit 15, Quick response off.
# WITHOUT=1 before the command starts it without the M1 part.
D="${0:A:h}"; R="$HOME/Library/Application Support/Silvex"
if pgrep -f 'winmac[.]exe run .*scarlett_master' >/dev/null; then echo "The game is already running. Close it first."; read -k1; exit 1; fi
export WINMAC_ROOT="$D/Engines/Smooth-mods" WINMAC_SUPPORT_DIR="$R" WINMAC_METAL_CACHE="$D/MetalCache-Smooth"
export SILVEX_OUTPUT=1920x1080 SILVEX_FG=1 SILVEX_SCALE=50 SILVEX_FG_MULTIPLIER=3 SILVEX_SCREEN_BLUR=0 SILVEX_HEAT_HAZE=0 SILVEX_LIGHT_WORLD=1 SILVEX_PRESENT_HZ=15 SILVEX_FULLSCREEN=0 SILVEX_SAVED_ID=1 SILVEX_HUD_LABEL=1
export WINMAC_METAL_FPS_OVERLAY=1 WINMAC_MOUSE_SENS=1 WINMAC_MOUSE_PAD=1 WINMAC_STEER_RAMP=1 WINMAC_MESH_COMPUTE=1
export WINMAC_MESH_COMPUTE_INDEXED=1 WINMAC_MESH_COMPUTE_PLANES=1 WINMAC_MESH_COMPUTE_SORT=1 WINMAC_MESH_COMPUTE_CLEAN=1 WINMAC_MESH_COMPUTE_FAST=2 WINMAC_MESH_COMPUTE_EMPTY=1 WINMAC_SHADER_CLEAN_FOR=known WINMAC_WIRE_COMPUTE=1
export WINMAC_MESH_FORM_AHEAD=1
export WINMAC_FORMS_READY=1   # uses the shapes made by "Prepare Silvex M1 shapes.command"
export WINEDLLOVERRIDES="xinput1_4=n,b" SILVEX_MODS="$D/Engines/Smooth-mods/target/x86_64-pc-windows-gnullvm/release/mods"
export WINMAC_FG_CRACKS=1 WINMAC_FG_STAY=1   # cleaner made frames; about 1.4 ms
export WINMAC_FG_LINE_DRAWN=1   # holds 3 pictures per real frame
[ "${WITHOUT:-0}" = 1 ] && export WINMAC_MESH_COMPUTE=0
L="$D/Logs/$(date +%Y-%m-%d-%H%M%S)-mods.log"; echo "Starting Silvex M1 with mods and all fixes. First start: Superman opens its menu by itself, Esc closes it. This window can stay in the background."; echo "Log: $L"
/bin/zsh -f "/Applications/Silvex.app/Contents/Resources/Play Silvex.command" 7 "$HOME/Games/GAME/game/game_scarlett_master.exe" > "$L" 2>&1 < /dev/null
WINEPREFIX="$WINMAC_ROOT/target/wineprefix-play" "$WINMAC_ROOT/target/wine-cx/bin/wineserver" -k 2>/dev/null
echo "The game has ended."

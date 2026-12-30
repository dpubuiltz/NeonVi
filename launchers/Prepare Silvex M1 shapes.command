#!/bin/zsh
# Makes the programs of the M1 shapes part ahead of playing, once; seconds when none is missing. It stops by itself when
# the game starts, and the next start goes on from there. Now and then a helper program stops answering and all the others
# wait for it: when nothing has moved for 90 seconds, this starts the work again, and it goes on where it stopped.
# Belongs beside "Play Silvex M1 smooth.command"; the version with mods gets its share as well when it is there.
D="${0:A:h}"; R="$HOME/Library/Application Support/Silvex"; PLAY="$D/Play Silvex M1 smooth.command"
SILVEX="/Applications/Silvex.app/Contents/Resources/Play Silvex.command"
GAME="$HOME/Games/GAME/game/game_scarlett_master.exe"
STILL=90; EVERY=5
[ -f "$PLAY" ] || { echo "Not found: $PLAY"; read -k1; exit 1; }
game() { pgrep -f 'winmac[.]exe run .*scarlett_master' >/dev/null; }
if game; then echo "The game is running. Close it first."; read -k1; exit 1; fi
eval "$(grep '^export ' "$PLAY")" # the game's own switches: with others it would make programs the game does not ask for
export SILVEX_PREPARE=0 WINMAC_NATIVE_PREBUILD=0 WINMAC_PREWARM=only WINMAC_PREPARE_FORMS=1
LOG="$(mktemp -t silvex-shapes)"; p=0

stopit() { # this version's own preparation, never a game that runs
  [ $p -gt 0 ] && kill -9 $p 2>/dev/null
  game && return
  WINEPREFIX="$WINMAC_ROOT/target/wineprefix-play" "$WINMAC_ROOT/target/wine-cx/bin/wineserver" -k 2>/dev/null
  sleep 1; pkill -9 -f "$WINMAC_ROOT/target/"; pkill -9 -f "$WINMAC_ROOT/tools/"; sleep 2
}
trap 'echo; echo "Stopped. The next start goes on from here."; stopit; rm -f "$LOG"; exit 1' INT TERM HUP

prepare() {
  export WINMAC_ROOT="$D/Engines/$1"
  local try last now still n rc re='prepared: ([0-9]+) of ([0-9]+)'
  for try in 1 2 3 4 5 6 7 8; do
    /bin/zsh -f "$SILVEX" 7 "$GAME" < /dev/null > "$LOG" 2>&1 & p=$!
    last=; still=0
    while kill -0 $p 2>/dev/null && [ $still -lt $STILL ]; do
      sleep $EVERY
      n="$(tr '\r' '\n' < "$LOG" | grep -v '^[[:space:]]*$' | tail -1)"; printf '\r\033[K%s' "${n[1,110]}"
      now="$n $(du -sk "$D/MetalCache-Smooth" 2>/dev/null | cut -f1)"
      if [ "$now" = "$last" ]; then still=$((still + EVERY)); else still=0; last="$now"; fi
    done
    echo
    if [ $still -lt $STILL ]; then
      wait $p 2>/dev/null; rc=$?
      n="$(tr '\r' '\n' < "$LOG" | grep 'Shapes prepared' | tail -1)"
      if [ -z "$n" ] && [ $rc -ne 0 ]; then echo "Silvex stopped with an error:"; tail -5 "$LOG"; return 1; fi
      if [[ "$n" =~ $re ]] && [ $match[1] -lt $match[2] ]; then echo "Not finished yet: $match[1] of $match[2]. Start this again and it goes on."; return 1; fi
      return 0
    fi
    if game; then echo "The game has started. The next start goes on from here."; return 1; fi
    echo "Nothing moved for $STILL seconds. Starting again, it goes on where it stopped."
    stopit
  done
  echo "It stood still 8 times. The game runs all the same: what is missing is made while playing."
  return 1
}

shaders() { print -r -- "$D/Engines/$1/target/wineprefix-play/drive_c/users/"*/AppData/Local/winmac/cache/shaders(N[1]); }
echo "Preparing the shapes. The first time takes about 8 minutes, later ones about a minute."
ok=1; prepare Smooth || ok=0
if [ $ok = 1 ] && [ -d "$D/Engines/Smooth-mods" ]; then
  a="$(shaders Smooth)"; b="$(shaders Smooth-mods)"
  [ -n "$a" ] && [ -n "$b" ] && cp -cRn "$a/" "$b/" 2>/dev/null
  prepare Smooth-mods || ok=0
fi
rm -f "$LOG"
[ $ok = 1 ] && echo "Finished. This window can be closed."

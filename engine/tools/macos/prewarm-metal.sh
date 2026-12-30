#!/bin/bash
# Called with the final game environment and the Wine path of the shader pack.
set -eu -o pipefail
wine=$1
exe=$2
pack=$3
jobs=$4
# SVX_PREPARE_FORMS=1: only the compute forms of the mesh pipelines (SVX_MESH_COMPUTE=1) that this copy has not
# prepared yet, with one line of progress. Ctrl-C, the file SVX_PREPARE_STOP names, or the game being started ends
# it cleanly; the next start goes on from there.
if [[ "${SVX_PREPARE_FORMS:-0}" == 1 ]]; then
    playing() { pgrep -f 'silvex[.]exe run ' >/dev/null; }
    [[ -n "$wine" ]] || { echo "Shapes are prepared through Wine: SVX_NATIVE_PREBUILD=0 is missing." >&2; exit 1; }
    if playing; then echo "The game is running. Close it, then start this again." >&2; exit 3; fi
    stop=${SVX_PREPARE_STOP:-$PWD/target/stop-forms}
    rm -f -- "$stop"
    log=$(mktemp "$PWD/target/prewarm.XXXXXXXX")
    trap ': > "$stop"; printf "\nStopping. What is done stays done.\n" >&2' INT TERM HUP
    # Now and then a helper of the translator stops answering, and everything waits for it. With no progress for 90
    # seconds (longer before the first and after the last one) the work starts again, and goes on where it stopped.
    tries=0 from=-1 since=$SECONDS said=-100
    while :; do
    set -m # a process group of its own, so Ctrl-C reaches only this script
    SVX_PREWARM=pipelines SVX_PREPARE_STOP="Z:${stop//\//\\}" "$wine" "$exe" translate --cache --pipelines --jobs "$jobs" "$pack" \
        > "$log" 2>&1 < /dev/null &
    job=$!
    set +m
    last=-1 moved=$SECONDS patience=180 stuck=0
    while kill -0 "$job" 2>/dev/null; do
        sleep 1 || true
        if (( SECONDS - moved >= patience && tries < 8 )) && [[ ! -e "$stop" ]]; then stuck=1; kill -9 -- "-$job" 2>/dev/null || true; break; fi
        if [[ ! -e "$stop" ]] && playing; then : > "$stop"; printf '\nThe game has started. Stopping.\n' >&2; fi
        line=$(tail -c 3000 "$log" | tr '\r' '\n' | grep -aEo '[0-9]+ of [0-9]+ forms to make' | tail -1) || line=
        [[ "$line" =~ ^([0-9]+)\ of\ ([0-9]+) ]] || continue
        made=${BASH_REMATCH[1]} all=${BASH_REMATCH[2]}
        if (( made != last )); then last=$made moved=$SECONDS; patience=$(( made < all ? 90 : 300 )); fi
        if (( from < 0 )); then from=$made since=$SECONDS; fi
        left=
        if (( made > from + 50 )); then left=", about $(( (SECONDS - since) * (all - made) / (made - from) / 60 + 1 )) min left"; fi
        if [[ -t 2 ]]; then printf '\rShapes prepared: %d of %d%s   ' "$made" "$all" "$left" >&2
        elif (( SECONDS - said >= 15 )); then said=$SECONDS; echo "Shapes prepared: $made of $all$left" >&2; fi
    done
    rc=0; wait "$job" 2>/dev/null || rc=$?
    echo >&2
    (( stuck )) || break
    tries=$(( tries + 1 )); echo "No progress for $patience seconds. Starting the rest again." >&2
    done
    grep -aE '^Compute forms: |^ +[0-9]+  skipped: |^metal_archive |^Error' "$log" || echo "The preparation ended early (code $rc). Log: $log" >&2
    exit "$rc"
fi
log=$(mktemp "$PWD/target/prewarm.XXXXXXXX")
trap 'printf "\nSVX_END %s\n" "$?" >> "$log"' EXIT
echo "Shader preparation log: $log" >&2
show_progress() {
    local window="$PWD/target/prewarm-window" source_file=tools/macos/prewarm-window.swift
    if [ ! -x "$window" ] || [ "$source_file" -nt "$window" ]; then
        if ! swiftc -swift-version 5 -target arm64-apple-macos15.0 "$source_file" -o "$window.$$" || ! mv -f "$window.$$" "$window"; then
            echo "Progress window unavailable. Continuing in the terminal." >&2
            return 0
        fi
    fi
    "$window" "$log" "$$" </dev/null >/dev/null 2>&1 &
}

# A startup delay doesn't mean there's any translation work. Wait for
# actual progress with new translations or compute PSO builds before opening a window.
progress() {
    local line shown=0
    while IFS= read -r line || [[ -n "$line" ]]; do
        printf '%s\n' "$line" >&2
        if [[ $shown == 0 && ${SVX_PREWARM_WINDOW:-1} != 0 &&
              $line == *" containers ("* && $line != *" containers (100%)"* &&
              ( $line =~ "cached, "[1-9][0-9]*" translated" || $line =~ "IR, "[1-9][0-9]*" compute" ) ]]; then
            shown=1
            show_progress
        fi
    done
}

if [[ -n "$wine" ]]; then
    SVX_PREWARM="${SVX_PREWARM:-auto}" "$wine" "$exe" translate --cache --jobs "$jobs" "$pack" 2>&1 |
        tee -a "$log" | progress
else
    SVX_PREWARM="${SVX_PREWARM:-auto}" "$exe" translate --cache --jobs "$jobs" "$pack" 2>&1 |
        tee -a "$log" | progress
fi
grep -Fq 'Shader pack scan skipped (previously processed).' "$log" && exit 0
grep -Eq '^containers +[1-9][0-9]* in .*: ([1-9][0-9]* already cached|[0-9]+ already cached, [1-9][0-9]* translated)' "$log" ||
    { echo "No usable shader entries reported for $pack" >&2; exit 1; }
# No Metal device, or a library of another version: every pipeline fails, and that is no finished preparation (#664).
if grep -Eq '^metal +0 graphics IR warmed, 0 compute PSOs built, 0 compute cached, [1-9][0-9]* failed' "$log"; then
    echo "No Metal pipeline could be prepared for $pack" >&2
    exit 1
fi

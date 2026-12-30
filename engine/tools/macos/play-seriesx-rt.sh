#!/bin/sh
# Launches the Series X profile with Metal hardware ray tracing (RAYS=1)
# and the M4 Max / Apple family 9 optimization set (tools/macos/sets/m4max-seriesx.txt).
# Any SVX_* variable set in front of this command overrides the set.
# Usage:
#   tools/macos/play-seriesx-rt.sh "/path/to/<title executable>.exe" [silvex arguments]
# Examples:
#   # 1440p + Virtual 4K UI (default: ~45-50 FPS with MetalFX 4 FG):
#   tools/macos/play-seriesx-rt.sh "/path/to/<title executable>.exe"
#   # 1080p unlocked 60 Hz (>30 FPS real rendered even with FG off, 60+ FPS with FG):
#   SVX_OUTPUT=1920x1080 SVX_FRAME_RATE=60 tools/macos/play-seriesx-rt.sh "/path/to/<title executable>.exe"
#   # Native 4K (~33 FPS with MetalFX 4 FG):
#   SVX_OUTPUT=3840x2160 SVX_VIRTUAL_4K_UI=0 tools/macos/play-seriesx-rt.sh "/path/to/<title executable>.exe"
RAYS="${RAYS:-1}" SVX_SET="${SVX_SET:-m4max-seriesx}" exec "$(dirname "$0")/repro-native.sh" "$@"

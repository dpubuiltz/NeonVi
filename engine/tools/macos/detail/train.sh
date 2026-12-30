#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# The weights of tools/metal/bridge/silvex-detail.h, made again from nothing but shapes drawn here. Prints the table; with `check`
# it says instead how far that is from the one in the header. Needs macOS with MetalFX; about a minute on an M5.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/silvex-detail.XXXXXX")
trap 'rm -rf "$work"' EXIT
cc="xcrun clang -fobjc-arc -O2 -w -framework Foundation -framework CoreGraphics -framework ImageIO"
$cc -framework CoreText "$here/shapes.m" -o "$work/shapes" &
$cc -framework Metal -framework MetalFX "$here/train.m" -o "$work/train" &
wait
"$work/shapes" "$work/1.png" 11 & "$work/shapes" "$work/2.png" 12 & wait
"$work/train" "$work/1.png" "$work/2.png" > "$work/table"
[ "${1:-}" = check ] || { cat "$work/table"; exit; }
python3 -I - "$work/table" "$here/../../metal/bridge/silvex-detail.h" <<'P'
import re, sys
def table(p):
    t = open(p).read(); t = t[t.index('DETAIL[96][12] = {') + 18:]; t = t[:t.index('};')]
    return [float(v) for v in re.findall(r'-?\d+(?:\.\d+)?', t)]
a, b = map(table, sys.argv[1:])
assert len(a) == len(b) == 96 * 12, (len(a), len(b))
far = max(abs(x - y) for x, y in zip(a, b))
print('detail weights: the largest difference is %.3f' % far)
sys.exit(far > 0.03)
P

#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""ahead-source.py <silvex-core folder>: puts silvex-core's shader into fg-ahead.h again, after it was changed there."""
import os, sys
here = os.path.dirname(os.path.abspath(__file__))
src = open(os.path.join(sys.argv[1], "screen/between.metal")).read()
# Only what pictures ahead of a frame need.
i, j = src.index("kernel void sx_between("), src.index("// The picture between its pixels, as sharp as on them")
src = src[:i] + src[j:]
def change(a, b):
    global src
    assert src.count(a) == 1, a[:60]
    src = src.replace(a, b)
change("write> out [[texture(6)]],\n                     constant Moment &m [[buffer(0)]], device const uint *cells",
       "write> out [[texture(6)]], texture2d<float> whole [[texture(7)]],\n                     constant Moment &m [[buffer(0)]], device const uint *cells")
k = src.index("kernel void sx_ahead(")
head, tail = src[:k], src[k:]
line = "    if (text_at(p, a, b, still)) { out.write(float4(b.read(at).rgb, 1), at); return; }"
assert tail.count(line) == 1
tail = tail.replace(line, """    // `whole` has the HUD where the title drew it apart from the world, and is the same picture otherwise.
    float3 full = whole.read(at).rgb, apart = abs(full - b.read(at).rgb);
    if (max3(apart.r, apart.g, apart.b) > 0.012f || text_at(p, a, b, still)) { out.write(float4(full, 1), at); return; }""")
src = head + tail
path = os.path.join(here, "fg-ahead.h")
text = open(path).read()
a, b = text.index('@R"METAL(') + len('@R"METAL('), text.index(')METAL"')
open(path, "w").write(text[:a] + src + text[b:])

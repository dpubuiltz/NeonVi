#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Silvex's name on the left (SILVEX_HUD_LABEL=1) and its counter on the right, for SDR and HDR10 output: each drawn in its corner
# and only when asked for, with every letter known.
# TEST_PICTURE=<folder> keeps the pictures.
set -eu
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/silvex-hud.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
python3 - "$ROOT/tools/metal/bridge" "$TMP/parts.h" <<'PY'
import sys
b,o=sys.argv[1:]
l=open(b+'/layer-hud.h').read(); h=open(b+'/hdr.h').read()
i=l.index('struct fps_hud_uniform {'); s=l[i:l.index('};',i)+2]
i=h.index('static NSString *const OUT_COLOUR_SOURCE'); c=h[i:h.index('";\n',i)+3]
open(o,'w').write(s+'\n'+c)
PY
cat > "$TMP/t.m" <<'M'
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <ImageIO/ImageIO.h>
#include <stdatomic.h>
static id<MTLDevice> device;
#include "parts.h"
static id<MTLLibrary> hdr_library(NSString *s, int out, NSError **e)
{
    MTLCompileOptions *o = [MTLCompileOptions new];
    o.preprocessorMacros = @{ @"HDR_OUT": @(out), @"PAPER_WHITE": @"203.0f", @"LAYER_SCALE": @"1.0f" };
    return [device newLibraryWithSource:[OUT_COLOUR_SOURCE stringByAppendingString:s] options:o error:e];
}
#define silvex_live_h
static _Atomic int silvex_live_noted, silvex_delay_last;
static const char *silvex_live_notes[1] = { "Cool" };
static void silvex_live_watch(void) {}
static int fps_overlay_enabled(void) { return !getenv("NO_FIGURES"); }
static int silvex_hud;
#include "hud.h"
int main(int c, char **v)
{ @autoreleasepool {
    device = MTLCreateSystemDefaultDevice();
    BOOL hdr = !strcmp(v[1], "hdr"), label = silvex_hud_label();
    MTLRenderPipelineDescriptor *d = [MTLRenderPipelineDescriptor new];
    MTLPixelFormat f = hdr ? MTLPixelFormatRGB10A2Unorm : MTLPixelFormatRGBA8Unorm;
    d.colorAttachments[0].pixelFormat = f;
    d.colorAttachments[0].blendingEnabled = YES;
    d.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorSourceAlpha;
    d.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
    id<MTLRenderPipelineState> p = silvex_hud_pipeline(d, hdr);
    if (!p) return 1;
    for (const char *s = "Silvex LauncherDev - @zidhuxd"; *s; s++) if (!strchr(SX_SET, *s)) return 2;
    struct fps_hud_uniform u;
    silvex_fill_hud(&u, 12, 48, 40, 0);
    if ((u.mark0 == 15 && u.mark1 == 14) != label || (u.count0 > 0) != fps_overlay_enabled()) return 3;
    enum { W = 1200, H = 400 };
    u.inv_target[0] = 1.0f / W; u.inv_target[1] = 1.0f / H;
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:W height:H mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget; td.storageMode = MTLStorageModeShared;
    id<MTLTexture> t = [device newTextureWithDescriptor:td];
    MTLRenderPassDescriptor *r = [MTLRenderPassDescriptor renderPassDescriptor];
    r.colorAttachments[0].texture = t; r.colorAttachments[0].loadAction = MTLLoadActionClear; r.colorAttachments[0].storeAction = MTLStoreActionStore;
    r.colorAttachments[0].clearColor = MTLClearColorMake(0.2, 0.3, 0.25, 1);
    id<MTLCommandBuffer> cb = [[device newCommandQueue] commandBuffer];
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:r];
    [e setRenderPipelineState:p];
    [e setVertexBytes:&u length:sizeof u atIndex:0]; [e setFragmentBytes:&u length:sizeof u atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:12];
    [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
    if (cb.error) return 4;
    NSMutableData *px = [NSMutableData dataWithLength:W * H * 4];
    [t getBytes:px.mutableBytes bytesPerRow:W * 4 fromRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0];
    const uint32_t *q = px.bytes;
    int left = 0, right = 0, middle = 0;
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {
        if (q[y * W + x] != q[W * H - 1]) { if (x < 400) left++; else if (x > 800) right++; else middle++; }
    }
    printf("silvex-hud: %s: %d pixels on the left, %d on the right\n", v[1], left, right);
    if ((left > 9000) != label || (right > 9000) != fps_overlay_enabled() || middle) return 5;
    if (c > 2) {
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef g = CGBitmapContextCreate(px.mutableBytes, W, H, 8, W * 4, cs, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
        CGImageRef im = CGBitmapContextCreateImage(g);
        CGImageDestinationRef to = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:@(v[2])], CFSTR("public.png"), 1, NULL);
        CGImageDestinationAddImage(to, im, NULL); CGImageDestinationFinalize(to);
    }
    return 0;
} }
M
# The counter's own source, without the two parts the test stands in for.
sed '/silvex-live.h"/d; /silvex-delay.h"/d' "$ROOT/tools/metal/bridge/silvex-hud.h" > "$TMP/hud.h"
clang -fobjc-arc -w -I"$TMP" "$TMP/t.m" -framework AppKit -framework Metal -framework IOKit -framework ImageIO -o "$TMP/t"
for out in sdr hdr; do for label in 0 1 name; do
    set --; [ "$label" != name ] || set -- NO_FIGURES=1
    env "$@" SILVEX_HUD_LABEL=$(echo $label | sed s/name/1/) "$TMP/t" $out ${TEST_PICTURE:+"$TEST_PICTURE/$out-$label.png"} || { echo "silvex-hud: $out label $label failed ($?)" >&2; exit 1; }
done; done
echo "silvex-hud: ok"

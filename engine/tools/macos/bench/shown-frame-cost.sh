#!/bin/sh
# What each picture on the screen costs the GPU after the title has rendered it, pass by pass, at a MacBook Air's sizes:
# 864x480 rendered, 1920x1080 built, 2940x1653 shown. The bridge's own programs on a made-up picture. No game, no window.
# Each number is the middle of nine runs of 40 passes that keep the GPU busy throughout, so its clock is the same for all.
set -eu
root="$(cd "$(dirname "$0")/../../.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/winmac-cost.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
sh "$root/tools/macos/metal-bridge.sh" "$tmp/out" none >/dev/null
sed -n '/^#import <AppKit\/AppKit.h>/,/^OBJC$/p' "$root/tools/macos/metal-bridge.sh" | sed '$d' > "$tmp/cost.m"
cat >> "$tmp/cost.m" <<'OBJC'
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "cost: line %d: %s\n", __LINE__, #x); exit(1); } } while (0)
enum { IW = 864, IH = 480, W = 1920, H = 1080, SW = 2940, SH = 1653, PASSES = 40, RUNS = 9 };
static id<MTLTexture> tex(MTLPixelFormat f, NSUInteger w, NSUInteger h, const void *px, NSUInteger row)
{
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO];
    d.storageMode = px ? MTLStorageModeShared : MTLStorageModePrivate;
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget | MTLTextureUsageShaderWrite;
    id<MTLTexture> t = [device newTextureWithDescriptor:d];
    CHECK(t);
    if (px) [t replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:px bytesPerRow:row];
    return t;
}
static int up(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return (x > y) - (x < y); }
static double cost(id<MTLCommandQueue> q, void (^pass)(id<MTLCommandBuffer>, int))
{
    double ms[RUNS];
    for (int r = -2; r < RUNS; r++) {
        id<MTLCommandBuffer> cb = [q commandBuffer];
        for (int i = 0; i < PASSES; i++) pass(cb, i);
        [cb commit]; [cb waitUntilCompleted];
        CHECK(cb.status == MTLCommandBufferStatusCompleted);
        if (r >= 0) ms[r] = (cb.GPUEndTime - cb.GPUStartTime) * 1e3 / PASSES;
    }
    qsort(ms, RUNS, sizeof *ms, up);
    return ms[RUNS / 2];
}
static void draw(id<MTLCommandBuffer> cb, id<MTLTexture> from, id<MTLTexture> to, id<MTLRenderPipelineState> how)
{
    MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
    p.colorAttachments[0].texture = to; p.colorAttachments[0].loadAction = MTLLoadActionDontCare; p.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
    [e setRenderPipelineState:how]; [e setFragmentTexture:from atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding];
}
int main(void)
{
    @autoreleasepool {
        static _Atomic u64 done, errors, gpu;
        struct init_args ia = { .abi = ABI };
        ia.completion = (u64)(uintptr_t)&done; ia.errors = (u64)(uintptr_t)&errors; ia.gpu_ns = (u64)(uintptr_t)&gpu;
        init(&ia); CHECK(ia.ok);
        id<MTLCommandQueue> q = [device newCommandQueue];
        uint32_t *px = malloc(W * H * 4), s = 7;
        for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) { // half detail, half smooth, as a street and a sky
            s = s * 1664525u + 1013904223u;
            uint32_t n = y > H / 2 ? (s >> 26) : 0, v = (uint32_t)((x * 3 + y * 5) / 64 % 160) + n;
            if (y > H / 2 && (x / 24 + y / 24) % 2) v += 30;
            px[y * W + x] = 0xff000000u | v << 16 | (v + 8) << 8 | v;
        }
        id<MTLTexture> plane = tex(MTLPixelFormatRGBA8Unorm, W, H, px, W * 4), before = tex(MTLPixelFormatRGBA8Unorm, W, H, px, W * 4);
        id<MTLTexture> shown = tex(MTLPixelFormatBGRA8Unorm, SW, SH, NULL, 0), kept = tex(MTLPixelFormatBGRA8Unorm, SW, SH, NULL, 0);
        id<MTLTexture> copy = tex(MTLPixelFormatRGBA8Unorm, W, H, NULL, 0), made = tex(MTLPixelFormatRGBA8Unorm, W, H, NULL, 0);
        float *z = malloc(IW * IH * 4); _Float16 *mv = malloc(IW * IH * 4);
        for (int i = 0; i < IW * IH; i++) { z[i] = 0.001f + 0.05f * (float)(i / IW) / IH; mv[2 * i] = -(_Float16)(4 + 12 * (i / IW) / IH); mv[2 * i + 1] = 1; }
        id<MTLTexture> depth = tex(MTLPixelFormatR32Float, IW, IH, z, IW * 4), motion = tex(MTLPixelFormatRG16Float, IW, IH, mv, IW * 4);
        CAMetalLayer *l = [CAMetalLayer layer]; l.device = device; l.pixelFormat = MTLPixelFormatBGRA8Unorm; layer = l;
        CHECK(make_present_pipeline(0));
        id<MTLRenderPipelineState> edge = edge_present_pipeline(MTLPixelFormatBGRA8Unorm), linear = present_linear_pipeline;
        CHECK(edge); CHECK(linear);
        MTLFXSpatialScalerDescriptor *d = [MTLFXSpatialScalerDescriptor new];
        d.inputWidth = W; d.inputHeight = H; d.outputWidth = SW; d.outputHeight = SH;
        d.colorTextureFormat = MTLPixelFormatRGBA8Unorm; d.outputTextureFormat = MTLPixelFormatBGRA8Unorm;
        d.colorProcessingMode = MTLFXSpatialScalerColorProcessingModePerceptual;
        id<MTLFXSpatialScaler> fx = [d newSpatialScalerWithDevice:device]; CHECK(fx);
        double c_copy = cost(q, ^(id<MTLCommandBuffer> cb, int i) {
            id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e copyFromTexture:plane toTexture:copy]; [e endEncoding]; });
        double c_fx = cost(q, ^(id<MTLCommandBuffer> cb, int i) { fx.colorTexture = copy; fx.outputTexture = kept; [fx encodeToCommandBuffer:cb]; });
        double c_same = cost(q, ^(id<MTLCommandBuffer> cb, int i) { draw(cb, i & 1 ? kept : shown, i & 1 ? shown : kept, linear); });
        double c_edge = cost(q, ^(id<MTLCommandBuffer> cb, int i) { draw(cb, plane, shown, edge); });
        double c_linear = cost(q, ^(id<MTLCommandBuffer> cb, int i) { draw(cb, plane, shown, linear); });
        // A made picture is drawn by the guard, which also reads the two real ones around it.
        id<MTLRenderPipelineState> guard = fg_guard_pipeline, guard_edge = edge_guard_pipeline(guard, MTLPixelFormatBGRA8Unorm);
        CHECK(guard); CHECK(guard_edge);
        double (^guarded)(id<MTLTexture>, id<MTLRenderPipelineState>) = ^(id<MTLTexture> from, id<MTLRenderPipelineState> how) {
            return cost(q, ^(id<MTLCommandBuffer> cb, int i) {
                MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
                p.colorAttachments[0].texture = shown; p.colorAttachments[0].loadAction = MTLLoadActionDontCare; p.colorAttachments[0].storeAction = MTLStoreActionStore;
                id<MTLRenderCommandEncoder> e = [cb renderCommandEncoderWithDescriptor:p];
                uint32_t on = 1;
                [e setRenderPipelineState:how]; [e setFragmentTexture:from atIndex:0]; [e setFragmentTexture:before atIndex:1]; [e setFragmentTexture:plane atIndex:2];
                [e setFragmentBytes:&on length:4 atIndex:0]; [e drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3]; [e endEncoding]; });
        };
        id<MTLTexture> other = tex(MTLPixelFormatBGRA8Unorm, SW, SH, NULL, 0);
        double g_fx = guarded(other, guard), g_linear = guarded(plane, guard), g_edge = guarded(plane, guard_edge);
        id<MTLFence> f = [device newFence];
        double c_made = cost(q, ^(id<MTLCommandBuffer> cb, int i) {
            CHECK(fg_project_encode_at(cb, f, plane, before, plane == copy ? plane : copy, made, depth, motion, 1, 1, 60, YES, NO, 0.25f * (1 + i % 3), i % 3 == 0, i % 3 == 2)); });
        // How close each comes to a sharp original of the panel's size that was scaled down to 1080p first.
        uint8_t *big = malloc(SW * SH * 4), *small = malloc(W * H * 4);
        for (int y = 0; y < SH; y++) for (int x = 0; x < SW; x++) {
            double dx = x - SW / 2.0, dy = y - SH / 2.0, r = sqrt(dx * dx + dy * dy);
            int v = 40 + 60 * y / SH;                                       // a sky
            if (fmod(r, 90) < 5) v = 230;                                   // round outlines
            if (y > SH * 2 / 3 && fmod(x + y * 0.37, 23) < 3) v = 210;      // rails and wires
            if (y < SH / 3 && (x / 9 + y / 14) % 7 == 0 && x % 9 < 6) v = 250; // small signs
            for (int c = 0; c < 3; c++) big[(y * SW + x) * 4 + c] = (uint8_t)(v - 12 * c);
            big[(y * SW + x) * 4 + 3] = 255;
        }
        for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) for (int c = 0; c < 4; c++) {
            double y0 = (double)y * SH / H, y1 = (double)(y + 1) * SH / H, x0 = (double)x * SW / W, x1 = (double)(x + 1) * SW / W, sum = 0, all = 0;
            for (int j = (int)y0; j < y1 && j < SH; j++) for (int i = (int)x0; i < x1 && i < SW; i++) {
                double w = (fmin(j + 1, y1) - fmax(j, y0)) * (fmin(i + 1, x1) - fmax(i, x0));
                sum += w * big[(j * SW + i) * 4 + c]; all += w;
            }
            small[(y * W + x) * 4 + c] = (uint8_t)lrint(sum / all);
        }
        id<MTLTexture> from = tex(MTLPixelFormatBGRA8Unorm, W, H, small, W * 4), first = tex(MTLPixelFormatBGRA8Unorm, W, H, NULL, 0);
        d.colorTextureFormat = MTLPixelFormatBGRA8Unorm;
        id<MTLFXSpatialScaler> fx2 = [d newSpatialScalerWithDevice:device]; CHECK(fx2);
        id<MTLBuffer> back = [device newBufferWithLength:SW * SH * 4 options:MTLResourceStorageModeShared];
        double near_to[3];
        for (int way = 0; way < 3; way++) {
            id<MTLCommandBuffer> cb = [q commandBuffer];
            if (way == 0) {
                id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder]; [e copyFromTexture:from toTexture:first]; [e endEncoding];
                fx2.colorTexture = first; fx2.outputTexture = kept; [fx2 encodeToCommandBuffer:cb];
            } else draw(cb, from, kept, way == 1 ? edge : linear);
            id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            [e copyFromTexture:kept sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(SW, SH, 1)
                      toBuffer:back destinationOffset:0 destinationBytesPerRow:SW * 4 destinationBytesPerImage:SW * SH * 4];
            [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
            const uint8_t *got = back.contents; double miss = 0;
            for (int i = 0; i < SW * SH; i++) for (int c = 0; c < 3; c++) { double m = got[4 * i + c] - big[4 * i + c]; miss += m * m; }
            near_to[way] = 10 * log10(255.0 * 255.0 / (miss / (SW * SH * 3.0)));
        }
        printf("close to the original: MetalFX %.2f dB, edge %.2f dB, linear %.2f dB (more is closer)\n", near_to[0], near_to[1], near_to[2]);
        CHECK(!atomic_load(&errors));
        printf("make one frame               %.3f ms\ncopy at 1080p                %.3f ms\nMetalFX spatial to the panel %.3f ms\ncopy at the panel's size     %.3f ms\n",
               c_made, c_copy, c_fx, c_same);
        printf("draw a made frame   after MetalFX %.3f, edge %.3f, linear %.3f ms\ndraw a real frame   after MetalFX %.3f, edge %.3f, linear %.3f ms\n", g_fx, g_edge, g_linear, c_same, c_edge, c_linear);
        // 12 rendered and 48 made frames a second, each drawn into a texture and copied to the screen (WINMAC_METALFX_FG_LINE).
        double each = 60 * c_same, make = 48 * c_made;
        double a = 60 * (c_copy + c_fx) + 48 * g_fx + 12 * c_same, b = 48 * g_edge + 12 * c_edge, c = 48 * g_linear + 12 * c_linear;
        printf("each second, 12 rendered and 48 made: making %.0f ms, copies to the screen %.0f ms, scaling MetalFX %.0f, edge %.0f, linear %.0f ms\n", make, each, a, b, c);
        fflush(stdout); _exit(0);
    }
}
OBJC
/usr/bin/clang -include "$tmp/out/winmac-family.h" -arch arm64 -mmacosx-version-min=15.0 -O1 -fobjc-arc -fvisibility=hidden \
    -Wno-unused-function -Wno-unused-parameter -DWM_USB_AUDIO_TRIAL -framework IOKit \
    -iquote "$root/tools/metal/frame-replay" -iquote "$root/tools/metal/bridge" -I"$root/tools/metal/bridge" -I"$root" \
    "$root/tools/metal/bridge/dualsense.m" -x objective-c "$tmp/cost.m" -framework CoreAudio -framework GameController \
    -framework CoreHaptics -framework Metal -framework MetalFX -framework QuartzCore -framework Foundation -framework AppKit -o "$tmp/cost"
WINMAC_METALFX_FG_GUARD=1 "$tmp/cost" 2> "$tmp/log" || { tail -20 "$tmp/log" >&2; exit 1; }

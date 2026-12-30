// SPDX-License-Identifier: GPL-3.0-or-later
// How far made frames are from the truth at a far tree in front of the sky, and beside a post that passes close by.
// clang -O2 -fobjc-arc -framework Metal -framework Foundation calm.m -o calm && SVX_FG_CALM=1 ./calm
#import <Foundation/Foundation.h>
#include "projected.h"
enum { W = 960, H = 544, OW = 1920, OH = 1088 };
static float hash(int x, int y, int s) { unsigned n = (unsigned)x * 374761393u + (unsigned)y * 668265263u + (unsigned)s * 2147483647u; n = (n ^ (n >> 13)) * 1274126177u; return (float)((n ^ (n >> 16)) & 0xffff) / 65535; }
static const float leafV[2] = { 6.4f, 0.7f }, skyV[2] = { 6.1f, 0.7f }, postV[2] = { 31, 1.5f }; // pixels of the small picture a frame
// What is seen at a place at a time: 0 sky, 1 leaf, 2 post. `f` >= 0: leaves as thin as a pixel come and go, as they do in the game.
static float turned[16], speed = 1;
static float at(float time) { int i = (int)floorf(time); if (i < 0) return time * speed; return turned[i] + (time - i) * (turned[i + 1] - turned[i]); }
static int scene(float x, float y, float time, int f, float *c)
{
    time = at(time);
    float px = x - time * postV[0] - 120;
    if (fabsf(px) < 9) { c[0] = 0.16f; c[1] = 0.15f; c[2] = 0.17f + 0.05f * (px > 0); return 2; }
    float lx = x - time * leafV[0], ly = y - time * leafV[1]; int cx = (int)floorf(lx / 1.7f), cy = (int)floorf(ly / 1.7f);
    float r = hypotf(lx - 380, (ly - 260) * 1.1f), leaf = hash(cx, cy, 1), clump = hash((int)floorf(lx / 23), (int)floorf(ly / 19), 2);
    if (r < 330 && leaf < 0.38f + 0.35f * clump && !(f >= 0 && leaf > 0.30f && hash(cx, cy, 77 + f) < 0.25f)) { float g = 0.10f + 0.22f * hash(cx, cy, 3); c[0] = g * 0.7f; c[1] = g; c[2] = g * 0.45f; return 1; }
    float bx = x - time * skyV[0], by = y - time * skyV[1]; if (getenv("HOUSES") && by > 60) { float w = hash((int)floorf(bx / 13), (int)floorf(by / 11), 5); int gap = fmodf(bx + 9000, 13) < 3 || fmodf(by + 9000, 11) < 3; float g = gap ? 0.30f : 0.12f + 0.75f * w * w; c[0] = g; c[1] = g * 0.9f; c[2] = g * 0.8f; return 0; }
    float sx = x - time * skyV[0]; c[0] = 0.62f + 0.06f * sinf(sx * 0.02f); c[1] = 0.72f + 0.04f * sinf(y * 0.03f); c[2] = 0.88f; return 0;
}
static id<MTLDevice> gpu;
static id<MTLTexture> make(int w, int h, MTLPixelFormat f) { MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO]; d.storageMode = MTLStorageModeShared; d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget; return [gpu newTextureWithDescriptor:d]; }
static void picture(id<MTLTexture> t, float time, int f)
{
    uint8_t *o = malloc(OW * OH * 4);
    dispatch_apply(OH, dispatch_get_global_queue(0, 0), ^(size_t y) { for (int x = 0; x < OW; x++) { float s[3] = {0}, c[3]; for (int i = 0; i < 4; i++) { scene((x + 0.25f + 0.5f * (i & 1)) * 0.5f, (y + 0.25f + 0.5f * (i >> 1)) * 0.5f, time, f, c); for (int k = 0; k < 3; k++) s[k] += c[k] / 4; } uint8_t *p = o + (y * OW + x) * 4; for (int k = 0; k < 3; k++) p[k] = (uint8_t)lroundf(s[k] * 255); p[3] = 255; } });
    [t replaceRegion:MTLRegionMake2D(0, 0, OW, OH) mipmapLevel:0 withBytes:o bytesPerRow:OW * 4]; free(o);
}
int main(void)
{
    @autoreleasepool {
    static const float hand[9] = { 1, 1.5f, 0.6f, 1.4f, 0.5f, 1.2f, 1.7f, 0.8f, 1.3f };
    if (getenv("SPEED")) speed = atof(getenv("SPEED"));
    for (int i = 0; i < 15; i++) turned[i + 1] = turned[i] + speed * (getenv("HAND") ? hand[i % 9] : 1);
    double side = 0; long sides = 0;
    gpu = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [gpu newCommandQueue]; id<MTLFence> gate = [gpu newFence];
    id<MTLTexture> col[2] = { make(OW, OH, MTLPixelFormatRGBA8Unorm), make(OW, OH, MTLPixelFormatRGBA8Unorm) }, out = make(OW, OH, MTLPixelFormatRGBA8Unorm), truth = make(OW, OH, MTLPixelFormatRGBA8Unorm), ui = make(OW, OH, MTLPixelFormatRGBA8Unorm);
    id<MTLTexture> z = make(W, H, MTLPixelFormatR32Float), m = make(W, H, MTLPixelFormatRG16Float);
    double miss[2] = {0}, jump = 0; long many[2] = {0}, jumps = 0; static float last[OW * OH]; int have = 0; double gpuMs = 0; int runs = 0;
    for (int f = 0; f < 9; f++) {
        picture(col[f & 1], f, f); picture(ui, f, f);
        float *zd = malloc(W * H * 4); __fp16 *md = malloc(W * H * 4); float jx = hash(f, 5, 9) - 0.5f, jy = hash(f, 6, 9) - 0.5f;
        for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) { float c[3]; int k = scene(x + 0.5f + jx, y + 0.5f + jy, f, f, c); zd[y * W + x] = k == 2 ? 0.03f : k ? 0.0012f : 0; const float *v = k == 2 ? postV : k ? leafV : skyV; float d = at(f) - at(f - 1); md[(y * W + x) * 2] = -v[0] * d; md[(y * W + x) * 2 + 1] = -v[1] * d; }
        [z replaceRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0 withBytes:zd bytesPerRow:W * 4]; [m replaceRegion:MTLRegionMake2D(0, 0, W, H) mipmapLevel:0 withBytes:md bytesPerRow:W * 4]; free(zd); free(md);
        for (int i = 1; i <= 2; i++) {
            float t = i / 3.0f; id<MTLCommandBuffer> cb = [q commandBuffer];
            if (!f) picture(col[1], 0, 0);
            if (!fg_project_encode_at(cb, gate, col[f & 1], col[!(f & 1)], ui, out, z, m, 1, 1, 50, YES, f == 0, t, i == 1, i == 2)) { [cb commit]; if (f > 0) { fprintf(stderr, "not made\n"); return 1; } continue; }
            [cb commit]; [cb waitUntilCompleted]; gpuMs += (cb.GPUEndTime - cb.GPUStartTime) * 1000; runs++;
            if (f < 3) continue;
            // t: how far from the older picture to the newer
            float time = f - 1 + t; picture(truth, time, -1); uint8_t *a = malloc(OW * OH * 4), *b = malloc(OW * OH * 4); [out getBytes:a bytesPerRow:OW * 4 fromRegion:MTLRegionMake2D(0, 0, OW, OH) mipmapLevel:0]; [truth getBytes:b bytesPerRow:OW * 4 fromRegion:MTLRegionMake2D(0, 0, OW, OH) mipmapLevel:0];
            for (int y = 40; y < OH - 40; y++) for (int x = 0; x < OW; x++) { if (x == 90) x = OW - 90; float e = (a[(y * OW + x) * 4 + 1] - b[(y * OW + x) * 4 + 1]) / 2.55f; side += e * e; sides++; }
            time = at(time);
            float post = (time * postV[0] + 120) * 2;
            for (int y = 60; y < OH - 60; y++) for (int x = 100; x < OW - 100; x++) {
                float lx = x * 0.5f - time * leafV[0] - 380, ly = (y * 0.5f - time * leafV[1] - 260) * 1.1f; int near = fabsf(x - post) < 110; if (!near && lx * lx + ly * ly > 300 * 300) continue;
                float e = (a[(y * OW + x) * 4 + 1] - b[(y * OW + x) * 4 + 1]) / 2.55f; miss[near] += e * e; many[near]++;
                // the same leaf in the made picture before: how much its error changed is what shimmers
                if (!near) { int ox = (int)lroundf(x - (time) * leafV[0] * 2) + 400, oy = (int)lroundf(y - time * leafV[1] * 2) + 100; if (ox >= 0 && ox < OW && oy >= 0 && oy < OH) { float *l = &last[oy * OW + ox]; if (have) { jump += fabsf(e - *l); jumps++; } *l = e; } }
            }
            have = 1; free(a); free(b);
            if (f == 6 && i == 1 && getenv("SAVE")) { FILE *o = fopen(getenv("SAVE"), "wb"); fprintf(o, "P6\n%d %d\n255\n", 700, 420); uint8_t *g = malloc(OW * OH * 4); [out getBytes:g bytesPerRow:OW * 4 fromRegion:MTLRegionMake2D(0, 0, OW, OH) mipmapLevel:0]; for (int y = 300; y < 720; y++) for (int x = 380; x < 1080; x++) { uint8_t *p = g + (y * OW + x) * 4; fputc(p[0], o); fputc(p[1], o); fputc(p[2], o); } fclose(o); free(g); }
        }
    }
    printf("far tree: error %.2f, shimmer %.2f | beside the post: error %.2f | screen edges: error %.2f | %.2f ms a made frame\n", sqrt(miss[0] / many[0]), jump / jumps, sqrt(miss[1] / many[1]), sqrt(side / sides), gpuMs / runs);
    } return 0;
}

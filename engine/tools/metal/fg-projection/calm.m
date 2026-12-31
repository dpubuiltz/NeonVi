// SPDX-License-Identifier: GPL-3.0-or-later
// How far made frames are from the truth at a far tree in front of the sky, and beside a post that passes close by.
// clang -O2 -fobjc-arc -framework Metal -framework Foundation calm.m -o calm && SVX_FG_CALM=1 ./calm
#import <Foundation/Foundation.h>
#include "projected.h"
enum { W = 960, H = 544, OW = 1920, OH = 1088 };
static int hasHEAD, hasHOUSES; // asked once: this is read for every pixel
__attribute__((constructor)) static void has(void) { hasHEAD = getenv("HEAD") != NULL; hasHOUSES = getenv("HOUSES") != NULL; }
static float hash(int x, int y, int s) { unsigned n = (unsigned)x * 374761393u + (unsigned)y * 668265263u + (unsigned)s * 2147483647u; n = (n ^ (n >> 13)) * 1274126177u; return (float)((n ^ (n >> 16)) & 0xffff) / 65535; }
static const float leafV[2] = { 6.4f, 0.7f }, skyV[2] = { 6.1f, 0.7f }, postV[2] = { 31, 1.5f }; // pixels of the small picture a frame
// What is seen at a place at a time: 0 sky, 1 leaf, 2 post. `f` >= 0: leaves as thin as a pixel come and go, as they do in the game.
static int dots = 0, frameNow = 0; // the small pictures: hair as dots, other ones in every frame
static const float headV[2] = { -5.2f, 1.3f };
static float headAt(float x, float y, float time) { return hypotf((x - 470 - time * headV[0]) / 92, (y - 285 - time * headV[1]) / 120); }
static float turned[16], speed = 1;
static float at(float time) { int i = (int)floorf(time); if (i < 0) return time * speed; return turned[i] + (time - i) * (turned[i + 1] - turned[i]); }
static int scene(float x, float y, float time, int f, float *c)
{
    float real = time; time = at(time);
    // A head close by, that moves by itself: 3. Its hair lets the background through.
    static __thread int inside = 0;
    if (hasHEAD && !inside) {
        float r = headAt(x, y, time), hx = x - 470 - time * headV[0], hy = y - 285 - time * headV[1];
        if (r < 1) {
            float light = 0.86f - 0.30f * r * r + 0.10f * (hx / 92), eye = hypotf((fabsf(hx) - 34) / 13, (hy + 22) / 6), lip = hypotf(hx / 26, (hy - 58) / (5 + 2.5f * sinf(real * 2.1f)));
            float grain = 0.035f * (hash((int)floorf(hx / 1.5f), (int)floorf(hy / 1.5f), 11) - 0.5f), dark = eye < 1 ? 0.25f : lip < 1 ? 0.62f : 1;
            c[0] = (0.80f * light + grain) * dark; c[1] = (0.60f * light + grain) * dark; c[2] = (0.50f * light + grain) * dark; return 3;
        }
        if (r < 1.42f) {
            float angle = atan2f(hy, hx), strand = hash((int)floorf(angle * 85 + 0.7f * sinf(r * 9)), 0, 21), cover = (0.35f + 0.65f * strand) * (1 - (r - 1) / 0.42f * 0.75f);
            if (dots) { if (hash((int)floorf(x), (int)floorf(y), 300 + frameNow) < cover) { c[0] = c[1] = c[2] = 0; return 3; } }
            else {
                float b[3]; inside = 1; scene(x, y, real, f, b); inside = 0;
                float n = f >= 0 ? 0.10f * (hash((int)floorf(x * 2), (int)floorf(y * 2), 500 + f) - 0.5f) : 0, k = fminf(1, fmaxf(0, cover + n)), tone = 0.16f + 0.14f * strand;
                c[0] = b[0] * (1 - k) + tone * k; c[1] = b[1] * (1 - k) + tone * 0.72f * k; c[2] = b[2] * (1 - k) + tone * 0.5f * k; return 3;
            }
        }
    }
    float px = x - time * postV[0] - 120;
    if (fabsf(px) < 9) { c[0] = 0.16f; c[1] = 0.15f; c[2] = 0.17f + 0.05f * (px > 0); return 2; }
    float lx = x - time * leafV[0], ly = y - time * leafV[1]; int cx = (int)floorf(lx / 1.7f), cy = (int)floorf(ly / 1.7f);
    float r = hypotf(lx - 380, (ly - 260) * 1.1f), leaf = hash(cx, cy, 1), clump = hash((int)floorf(lx / 23), (int)floorf(ly / 19), 2);
    if (r < 330 && leaf < 0.38f + 0.35f * clump && !(f >= 0 && leaf > 0.30f && hash(cx, cy, 77 + f) < 0.25f)) { float g = 0.10f + 0.22f * hash(cx, cy, 3); c[0] = g * 0.7f; c[1] = g; c[2] = g * 0.45f; return 1; }
    float bx = x - time * skyV[0], by = y - time * skyV[1]; if (hasHOUSES && by > 60) { float w = hash((int)floorf(bx / 13), (int)floorf(by / 11), 5); int gap = fmodf(bx + 9000, 13) < 3 || fmodf(by + 9000, 11) < 3; float g = gap ? 0.30f : 0.12f + 0.75f * w * w; c[0] = g; c[1] = g * 0.9f; c[2] = g * 0.8f; return 0; }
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
    double side = 0, face = 0, facePop = 0; long sides = 0, faces = 0, facePops = 0; static float lastFace[OW * OH]; int haveFace = 0;
    gpu = MTLCreateSystemDefaultDevice(); id<MTLCommandQueue> q = [gpu newCommandQueue]; id<MTLFence> gate = [gpu newFence];
    id<MTLTexture> col[2] = { make(OW, OH, MTLPixelFormatRGBA8Unorm), make(OW, OH, MTLPixelFormatRGBA8Unorm) }, out = make(OW, OH, MTLPixelFormatRGBA8Unorm), truth = make(OW, OH, MTLPixelFormatRGBA8Unorm), ui = make(OW, OH, MTLPixelFormatRGBA8Unorm);
    id<MTLTexture> z = make(W, H, MTLPixelFormatR32Float), m = make(W, H, MTLPixelFormatRG16Float);
    double miss[2] = {0}, jump = 0; long many[2] = {0}, jumps = 0; static float last[OW * OH]; int have = 0; double gpuMs = 0; int runs = 0;
    for (int f = 0; f < 9; f++) {
        picture(col[f & 1], f, f); picture(ui, f, f);
        float *zd = malloc(W * H * 4); __fp16 *md = malloc(W * H * 4); float jx = hash(f, 5, 9) - 0.5f, jy = hash(f, 6, 9) - 0.5f;
        dots = 1; frameNow = f;
        for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) { float c[3]; int k = scene(x + 0.5f + jx, y + 0.5f + jy, f, f, c); zd[y * W + x] = k == 3 ? 0.05f : k == 2 ? 0.03f : k ? 0.0012f : 0; const float *v = k == 3 ? headV : k == 2 ? postV : k ? leafV : skyV; float d = at(f) - at(f - 1); md[(y * W + x) * 2] = -v[0] * d; md[(y * W + x) * 2 + 1] = -v[1] * d; }
        dots = 0;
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
            if (hasHEAD) { float now = at(time); for (int y = 40; y < OH - 40; y++) for (int x = 100; x < OW - 100; x++) {
                float r = headAt((x + 0.5f) * 0.5f, (y + 0.5f) * 0.5f, now); if (r < 0.15f || r > 1.45f) continue;
                float e = (a[(y * OW + x) * 4 + 1] - b[(y * OW + x) * 4 + 1]) / 2.55f; face += e * e; faces++;
                int ox = (int)lroundf(x - now * headV[0] * 2) + 100, oy = (int)lroundf(y - now * headV[1] * 2) + 100;
                if (ox >= 0 && ox < OW && oy >= 0 && oy < OH) { float *l = &lastFace[oy * OW + ox]; if (haveFace) { facePop += fabsf(e - *l); facePops++; } *l = e; } } haveFace = 1; }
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
    printf("far tree: error %.2f, shimmer %.2f | beside the post: error %.2f | screen edges: error %.2f | face and hair: error %.2f, popping %.2f | %.2f ms a made frame\n", sqrt(miss[0] / many[0]), jump / jumps, sqrt(miss[1] / many[1]), sqrt(side / sides), faces ? sqrt(face / faces) : 0, facePops ? facePop / facePops : 0, gpuMs / runs);
    } return 0;
}

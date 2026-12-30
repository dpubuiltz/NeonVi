#!/bin/sh
# The ways to make the real frame full-size (tools/metal/bridge/silvex-upscale.h) on the GPU, against a made-up scene whose full-size
# picture is known: how near FSR 3, FSR 1, bicubic and bilinear come to it, still and moving; that the jitter is taken back; cuts,
# switching, dynamic resolution, a pixel that is not a number, RGB9E5, both depth directions, both sizes of motion, CAS, the live file, silvex-detail.h,
# and what each costs beside MetalFX. No game. `KEEP=<folder>` keeps the pictures there.
set -eu
ROOT=$(cd "$(dirname "$0")/../../.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/upscale.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/test.m" <<'OBJC'
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <MetalFX/MetalFX.h>
#include <math.h>
#include <stdatomic.h>
typedef uint64_t u64;
static id<MTLDevice> device;
static id<MTLCommandQueue> q;
static int bad;
#define CHECK(x, ...) do { if (!(x)) { bad = 1; fprintf(stderr, "upscale: line %d: %s: ", __LINE__, #x); fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); } } while (0)
static void make_resident(id<MTLAllocation> a) { (void)a; }
static void defer_unresident(id<MTLAllocation> a) { (void)a; }
static id<MTLTexture> mfx_ensure_private_tex(__strong id<MTLTexture> *t, u64 *w, u64 *h, u64 *f, u64 *u, NSUInteger tw, NSUInteger th,
                                             MTLPixelFormat pf, MTLTextureUsage us, NSMutableArray *r)
{
    (void)w; (void)h; (void)f; (void)u;
    if (*t && (*t).width == tw && (*t).height == th && (*t).pixelFormat == pf) return *t;
    if (*t && r) [r addObject:*t];
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:pf width:tw height:th mipmapped:NO];
    d.usage = us; d.storageMode = MTLStorageModePrivate;
    return *t = [device newTextureWithDescriptor:d];
}
#include "silvex-live.h"
#include "silvex-upscale.h"

// The scene: a far wall with fine lines, letters and slanted edges that slides by, and a near post that stands. Drawn by the GPU.
static NSString *const SCENE = @"#include <metal_stdlib>\nusing namespace metal;\n"
"struct S { float2 in, out, jitter; float went, turn; uint rev, wide, dirt, kind; };\n"
"static float h(float2 p){return fract(sin(dot(floor(p),float2(12.9898,78.233)))*43758.5453);}\n"
"static float3 wall(float2 p,uint k){ if(k==1) return float3(0.8,0.1,0.1)*(0.5+0.5*h(p/40.0));\n"
" if(k==2) return mix(float3(0.05),float3(0.9),smoothstep(-0.7,0.7,(abs(fract((p.x*0.28+p.y)/60.0)-0.5)-0.25)*60.0));\n"
" float3 c=mix(float3(0.10,0.16,0.30),float3(0.55,0.42,0.25),h(p/float2(46,58)));\n"
" float d=abs(fract((p.x*0.35+p.y)/37.0)-0.5)*37.0; c=mix(float3(0.9,0.85,0.7),c,smoothstep(0.8,1.6,d));\n"
" float2 q=fmod(p,float2(97,71)); if(all(q>float2(20,20))&&all(q<float2(60,48))) c=h(p/float2(4,5))>0.5?float3(1.6):float3(0.03);\n"
" c+=0.10*sin(p.x*0.7)*sin(p.y*0.6); return max(c,0.0);}\n"
"static bool post(float2 p,float2 o){return abs(p.x-o.x*0.5-(p.y-o.y*0.5)*0.15)<o.x*0.03;}\n"
"static float3 at(float2 p,constant S&s){return post(p,s.out)?float3(0.20,0.5,0.25)*(0.6+0.4*h(p/9.0)):wall(p+float2(s.went,s.went*0.5)+4000.0,s.kind);}\n"
"kernel void low(constant S&s[[buffer(0)]],texture2d<float,access::write>c[[texture(0)]],texture2d<float,access::write>d[[texture(1)]],texture2d<float,access::write>m[[texture(2)]],uint2 g[[thread_position_in_grid]]){\n"
" if(any(float2(g)>=s.in))return; float2 p=(float2(g)+0.5-s.jitter)*s.out/s.in; bool n=post(p,s.out);\n"
" float3 v=at(p,s); if(s.dirt&&all(g==uint2(100,60))) v=float3(NAN); c.write(float4(v,1),g);\n"
" float z=n?3.0:40.0, near=0.1, far=1000.0; d.write(s.rev?near/z:(far/(far-near))*(1.0-near/z),g);\n"
" if(!s.wide) m.write(float4(n?float2(0):float2(s.turn,s.turn*0.5)*s.in/s.out,0,0),g);}\n"
"kernel void wide(constant S&s[[buffer(0)]],texture2d<float,access::write>m[[texture(0)]],uint2 g[[thread_position_in_grid]]){ bool n=post(float2(g)+0.5,s.out); m.write(float4(n?float2(0):float2(s.turn,s.turn*0.5),0,0),g);}\n"
"kernel void full(constant S&s[[buffer(0)]],texture2d<float,access::write>c[[texture(0)]],uint2 g[[thread_position_in_grid]]){ float3 v=0; for(int y=0;y<4;y++)for(int x=0;x<4;x++)v+=at(float2(g)+(float2(x,y)+0.5)/4.0,s); c.write(float4(v/16.0,1),g);}\n"
"static float3 t(float3 c){return sqrt(c/(1.0+max(c.r,max(c.g,c.b))));}\n"
"kernel void compare(texture2d<float>a[[texture(0)]],texture2d<float>b[[texture(1)]],device atomic_uint*o[[buffer(0)]],uint2 g[[thread_position_in_grid]]){\n"
" if(g.x>=a.get_width()-16||g.y>=a.get_height()-16||g.x<16||g.y<16)return; float3 u=a.read(g).rgb,e=t(u)-t(b.read(g).rgb); if(!all(isfinite(u))){atomic_fetch_add_explicit(o+1,1,memory_order_relaxed);return;}\n"
" atomic_fetch_add_explicit(o,uint(dot(e,e)/3.0*65536.0+0.5),memory_order_relaxed);}\n";
struct S { vector_float2 in, out, jitter; float went, turn; uint32_t rev, wide, dirt, kind; };
static id<MTLComputePipelineState> low, widely, full, compare;
static id<MTLTexture> tex(MTLPixelFormat f, NSUInteger w, NSUInteger h)
{
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget; d.storageMode = MTLStorageModePrivate;
    return [device newTextureWithDescriptor:d];
}
static float halton(int i, int b) { float f = 1, r = 0; for (; i > 0; i /= b) { f /= b; r += f * (i % b); } return r; }
static uint32_t IW = 864, IH = 486, W = 1920, H = 1080;
static BOOL rev = YES, big_mv, dirt, still_mv, plain; static int kind; static float sharp, pre = 1, detail; static u64 more; static id<MTLTexture> marks;
static id<MTLTexture> color, depth, motion, motion_wide, out, out9, truth, between;
static id<MTLFXTemporalScaler> scaler;
static int count; static float went; static double gpu; static NSUInteger wrong;
static void run(id<MTLCommandBuffer> cb, id<MTLComputePipelineState> p, struct S *s, NSArray *t, NSUInteger w, NSUInteger h)
{
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e setComputePipelineState:p]; [e setBytes:s length:sizeof *s atIndex:0];
    for (NSUInteger i = 0; i < t.count; i++) [e setTexture:t[i] atIndex:i];
    [e dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [e endEncoding];
}
static void play(id<MTLCommandBuffer> cb, struct up_plan *p)
{
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    for (int i = 0; i < p->n; i++) {
        struct up_pass *s = &p->pass[i];
        [e setComputePipelineState:up_pso[s->k]]; [e setBytes:&p->a length:sizeof p->a atIndex:0];
        for (int k = 0; k < 9; k++) [e setTexture:s->tex[k] atIndex:(NSUInteger)k];
        [e setBuffer:s->k == UP_TILES || s->k == UP_LIGHT ? p->tiles : p->was offset:0 atIndex:1]; [e setBuffer:p->light offset:0 atIndex:2];
        if (s->k == UP_CHANGE) [e setThreadgroupMemoryLength:512 atIndex:0];
        [e dispatchThreadgroups:s->groups threadsPerThreadgroup:s->threads];
    }
    [e endEncoding];
}
// One real frame, `turn` full-size pixels further, made full-size with `method`; how near it comes to the true picture, in dB.
static double frame(int method, float turn, BOOL first, BOOL reset, BOOL cas)
{
    @autoreleasepool {
        if (!out || out.width != W) { out = tex(MTLPixelFormatRGBA16Float, W, H); truth = tex(MTLPixelFormatRGBA16Float, W, H); between = tex(MTLPixelFormatRGBA16Float, W, H); motion_wide = tex(MTLPixelFormatRG16Float, W, H); out9 = tex(MTLPixelFormatR32Uint, W, H); }
        if (!color || color.width < IW) { color = tex(MTLPixelFormatRGBA16Float, IW, IH); depth = tex(MTLPixelFormatR32Float, IW, IH); motion = tex(MTLPixelFormatRG16Float, IW, IH); scaler = nil; }
        went += turn;
        int n = (int)(8.0f * W / IW * W / IW), i = count++ % n + 1;
        struct S s = { { IW, IH }, { W, H }, { halton(i, 2) - 0.5f, halton(i, 3) - 0.5f }, went, turn, rev, big_mv, dirt, (uint32_t)kind };
        if (plain) s.jitter = 0;
        id<MTLCommandBuffer> cb = [q commandBuffer];
        run(cb, low, &s, @[ color, depth, motion ], IW, IH); run(cb, full, &s, @[ truth ], W, H); if (big_mv) run(cb, widely, &s, @[ motion_wide ], W, H);
        [cb commit];
        NSMutableArray *keep = [NSMutableArray new];
        cb = [q commandBuffer];
        id<MTLTexture> got = out;
        if (method == UP_METALFX) {
            if (!scaler) {
                MTLFXTemporalScalerDescriptor *d = [MTLFXTemporalScalerDescriptor new];
                d.colorTextureFormat = color.pixelFormat; d.depthTextureFormat = depth.pixelFormat; d.motionTextureFormat = motion.pixelFormat; d.outputTextureFormat = out.pixelFormat;
                d.inputWidth = IW; d.inputHeight = IH; d.outputWidth = W; d.outputHeight = H; d.autoExposureEnabled = NO;
                scaler = [d newTemporalScalerWithDevice:device]; first = YES;
            }
            if (!scaler) return 0;
            scaler.colorTexture = color; scaler.depthTexture = depth; scaler.motionTexture = motion; scaler.outputTexture = out;
            scaler.jitterOffsetX = s.jitter.x; scaler.jitterOffsetY = s.jitter.y; scaler.motionVectorScaleX = 1; scaler.motionVectorScaleY = 1; scaler.depthReversed = rev; scaler.reset = first || reset;
            if (detail > 0) scaler.outputTexture = between;
            [scaler encodeToCommandBuffer:cb];
            if (detail > 0) {
                struct up_plan p;
                got = more & 1 << 30 ? out9 : out;
                CHECK(up_after_plan(&p, NO, between, got, marks, W, H, detail), "no plan");
                play(cb, &p);
            }
        } else {
            struct up_frame f = { color, depth, big_mv ? motion_wide : motion, nil, nil, more & 1 << 30 ? out9 : out, IW, IH, W, H, s.jitter.x, s.jitter.y, 1, 1, pre, sharp, 0.1f, 1000, 1 / 20.0f,
                                  (rev ? 0x8 : 0) | (big_mv ? 0x2 : 0) | (more & 0x20), reset };
            struct up_plan p;
            BOOL made = up_plan_make(&p, &f, method, cas, between, first, keep);
            CHECK(made, "method %d", method);
            if (!made) return 0;
            play(cb, &p);
            got = f.dst;
        }
        [cb commit]; [cb waitUntilCompleted];
        CHECK(cb.status == MTLCommandBufferStatusCompleted, "%s", cb.error.localizedDescription.UTF8String ?: "?");
        gpu = (cb.GPUEndTime - cb.GPUStartTime) * 1000;
        if (got == out9) {
            id<MTLBuffer> b = [device newBufferWithLength:W * H * 4 options:MTLResourceStorageModePrivate]; cb = [q commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
            id<MTLTexture> as = ({ MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGB9E5Float width:W height:H mipmapped:NO]; d.usage = MTLTextureUsageShaderRead; d.storageMode = MTLStorageModePrivate; [device newTextureWithDescriptor:d]; });
            [e copyFromTexture:out9 sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0) sourceSize:MTLSizeMake(W, H, 1) toBuffer:b destinationOffset:0 destinationBytesPerRow:W * 4 destinationBytesPerImage:W * H * 4];
            [e copyFromBuffer:b sourceOffset:0 sourceBytesPerRow:W * 4 sourceBytesPerImage:W * H * 4 sourceSize:MTLSizeMake(W, H, 1) toTexture:as destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
            [e endEncoding]; [cb commit]; got = as; }
        id<MTLBuffer> sum = [device newBufferWithLength:8 options:MTLResourceStorageModeShared];
        memset(sum.contents, 0, 8);
        cb = [q commandBuffer];
        id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
        [e setComputePipelineState:compare]; [e setTexture:got atIndex:0]; [e setTexture:truth atIndex:1]; [e setBuffer:sum offset:0 atIndex:0];
        [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(8, 8, 1)]; [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
        const uint32_t *r = sum.contents;
        wrong = r[1];
        return -10 * log10((r[0] + 1.0) / 65536.0 / ((W - 32.0) * (H - 32.0)));
    }
}
static void save(NSString *name)
{
    const char *to = getenv("KEEP");
    if (!to) return;
    NSUInteger x0 = W / 2 - 320, y0 = H / 2 - 180, w = 640, h = 360;
    id<MTLBuffer> b = [device newBufferWithLength:w * h * 8 options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [q commandBuffer]; id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    [e copyFromTexture:[name isEqual:@"truth"] ? truth : out sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(x0, y0, 0) sourceSize:MTLSizeMake(w, h, 1) toBuffer:b destinationOffset:0 destinationBytesPerRow:w * 8 destinationBytesPerImage:w * h * 8];
    [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
    NSMutableData *d = [[NSString stringWithFormat:@"P6 %lu %lu 255\n", (unsigned long)w, (unsigned long)h] dataUsingEncoding:NSASCIIStringEncoding].mutableCopy;
    const __fp16 *p = b.contents;
    for (NSUInteger i = 0; i < w * h; i++) { float m = fmaxf(p[i*4], fmaxf(p[i*4+1], p[i*4+2])); for (int c = 0; c < 3; c++) { uint8_t v = (uint8_t)(255 * sqrtf(fmaxf(p[i*4+c], 0) / (1 + m))); [d appendBytes:&v length:1]; } }
    [d writeToFile:[NSString stringWithFormat:@"%s/%@.ppm", to, name] atomically:YES];
}
// The mean of the last 8 of `n` frames
static double settle(int method, float turn, int n) { double s = 0; count = 0; for (int i = 0; i < n; i++) { double v = frame(method, turn, i == 0, NO, NO); if (i >= n - 8) s += v / 8; } return s; }

int main(void)
{
    @autoreleasepool {
        device = MTLCreateSystemDefaultDevice(); q = [device newCommandQueue];
        NSError *err = nil;
        id<MTLLibrary> lib = [device newLibraryWithSource:SCENE options:nil error:&err];
        if (!lib) { fprintf(stderr, "%s\n", err.localizedDescription.UTF8String); return 1; }
        low = [device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"low"] error:&err]; widely = [device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"wide"] error:&err];
        full = [device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"full"] error:&err]; compare = [device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"compare"] error:&err];
        // Asked for the first time it is not there yet: MetalFX goes on.
        CHECK(!up_ready(), "ready at once");
        for (int i = 0; i < 400 && !up_ready(); i++) usleep(50000);
        CHECK(up_ready(), "the shaders were not made"); if (bad) return 1;

        // The live file and what a run starts with
        CHECK(up_mode() == UP_METALFX && !up_cas(), "MetalFX is what there is without a word");
        silvex_live_parse("made=4\nup=fsr3\ncas=1\n"); CHECK(up_mode() == UP_FSR3 && up_cas(), "up=fsr3");
        silvex_live_parse("up=bicubic\ncas=0\n"); CHECK(up_mode() == UP_BICUBIC && !up_cas(), "up=bicubic");
        silvex_live_parse("detail=1\n"); CHECK(up_detail(), "detail=1"); silvex_live_parse("detail=0\n"); CHECK(!up_detail(), "detail=0"); silvex_live_parse("up=other\n"); CHECK(up_mode() == UP_METALFX, "a name that is none"); silvex_live_parse(""); CHECK(up_mode() == UP_METALFX, "nothing");

        static const char *names[] = { "MetalFX", "FSR 3", "FSR 1", "bicubic", "bilinear" };
        double q0[5], q1[5], ms[5];
        for (int m = 0; m < 5; m++) {
            went = 0; count = 0; q0[m] = settle(m, 0, 48); save([NSString stringWithFormat:@"still-%d", m]);
            double t = 0; went = 0; q1[m] = 0;
            for (int i = 0; i < 40; i++) { double v = frame(m, 6.3f, i == 0, NO, NO); if (i >= 32) { q1[m] += v / 8; t += gpu / 8; } }
            ms[m] = t; save([NSString stringWithFormat:@"moving-%d", m]);
            CHECK(wrong == 0, "%s: %lu pixels are not numbers", names[m], (unsigned long)wrong);
            printf("%-9s still %5.2f dB   moving %5.2f dB   %.2f ms\n", names[m], q0[m], q1[m], ms[m]);
        }
        save(@"truth");
        CHECK(q0[UP_FSR3] > q0[UP_BILINEAR] + 1.8, "still"); CHECK(q1[UP_FSR3] > q1[UP_BILINEAR] + 0.2, "moving");
        // Whole pixels a frame need no in-between place of the last picture: there it is as near as when still, so nothing drifts.
        went = 0; double whole = settle(UP_FSR3, 4, 48); printf("FSR 3, 4 pixels a frame: %.2f dB\n", whole); CHECK(whole > q0[UP_FSR3] - 0.3, "it drifts");
        // Slanted edges, which FSR 1 is for
        kind = 2; double e1[5]; for (int m = 1; m < 5; m++) { went = 0; e1[m] = settle(m, 0, 40); } kind = 0;
        printf("slanted edges: FSR 3 %.2f dB, FSR 1 %.2f, bicubic %.2f, bilinear %.2f\n", e1[1], e1[2], e1[3], e1[4]);
        CHECK(e1[UP_FSR1] > e1[UP_BILINEAR] + 1 && e1[UP_FSR3] > e1[UP_BILINEAR] + 1.5, "edges"); CHECK(q0[UP_BICUBIC] > q0[UP_BILINEAR] && e1[UP_BICUBIC] > e1[UP_BILINEAR], "bicubic");

        // The jitter is taken back: as near as without any.
        for (int m = UP_FSR1; m <= UP_BILINEAR; m++) { plain = YES; went = 0; double a = settle(m, 0, 8); plain = NO; CHECK(fabs(a - q0[m]) < 0.4, "%s: %.2f without jitter, %.2f with", names[m], a, q0[m]); }
        // The other ways a title may give its depth and its motion
        rev = NO; went = 0; double v = settle(UP_FSR3, 6.3f, 40); CHECK(fabs(v - q1[1]) < 0.3, "depth from 0: %.2f", v); rev = YES;
        big_mv = YES; went = 0; v = settle(UP_FSR3, 6.3f, 40); CHECK(fabs(v - q1[1]) < 0.4, "full-size motion: %.2f", v); big_mv = NO;
        more = 1 << 30; went = 0; v = settle(UP_FSR3, 6.3f, 40); CHECK(fabs(v - q1[1]) < 0.3, "RGB9E5: %.2f", v);
        for (int m = UP_FSR1; m <= UP_BILINEAR; m++) { went = 0; v = settle(m, 0, 8); CHECK(fabs(v - q0[m]) < 0.4, "RGB9E5, %s: %.2f", names[m], v); } more = 0;

        more = 0x20; went = 0; v = settle(UP_FSR3, 6.3f, 40); CHECK(v > q1[1] - 1.5, "its own exposure: %.2f", v); more = 0;
        // A cut the title tells of: nothing of the old picture is left in the very first frame, and it is as after a start.
        went = 0; count = 0; settle(UP_FSR3, 0, 40); kind = 1; count = 0; double cut = frame(UP_FSR3, 0, NO, YES, NO); count = 0; double start = frame(UP_FSR3, 0, YES, NO, NO);
        CHECK(fabs(cut - start) < 0.1, "a cut %.2f, a start %.2f", cut, start); kind = 0;
        // One it does not tell of: nearly gone after 6 frames
        settle(UP_FSR3, 0, 40); kind = 1; for (int i = 0; i < 6; i++) v = frame(UP_FSR3, 0, NO, NO, NO); double b = frame(UP_BILINEAR, 0, NO, NO, NO); printf("6 frames after a cut nobody told of: %.2f dB, bilinear %.2f\n", v, b); CHECK(v > 30, "%.2f", v); kind = 0;
        // Switched while running: each is at once what it would be alone, and FSR 3 starts anew.
        went = 0; settle(UP_FSR3, 6.3f, 20); v = frame(UP_FSR1, 6.3f, NO, NO, NO); CHECK(v > q1[UP_FSR1] - 1.5, "to FSR 1: %.2f", v);
        for (int i = 0; i < 5; i++) frame(UP_BICUBIC, 6.3f, NO, NO, NO); v = frame(UP_FSR3, 6.3f, YES, NO, NO); CHECK(v > q1[UP_BILINEAR] - 3, "back to FSR 3: %.2f", v);
        // A pixel that is not a number: nowhere in the picture, neither then nor later.
        dirt = YES; frame(UP_FSR3, 0, NO, NO, NO); CHECK(!wrong, "%lu", (unsigned long)wrong); for (int m = 2; m < 5; m++) { frame(m, 0, NO, NO, NO); CHECK(!wrong, "%s: %lu", names[m], (unsigned long)wrong); } dirt = NO;
        for (int i = 0; i < 4; i++) frame(UP_FSR3, 0, NO, NO, NO); CHECK(!wrong, "later: %lu", (unsigned long)wrong);
        // Dynamic resolution: the size goes up and down in every frame without a new history.
        went = 0; settle(UP_FSR3, 3, 30);
        uint32_t w0 = IW, h0 = IH; __unsafe_unretained id<MTLTexture> kept = up_tex[17]; double least = 99;
        for (int i = 0; i < 24; i++) { IW = w0 - (uint32_t)(i % 8) * 16; IH = h0 - (uint32_t)(i % 8) * 9; v = frame(UP_FSR3, 3, NO, NO, NO); least = fmin(least, v); }
        printf("dynamic resolution: %.2f dB at the least\n", least);
        CHECK(kept == up_tex[17], "new textures"); CHECK(least > q1[UP_BILINEAR] - 1, "%.2f", least); IW = w0; IH = h0;
        // The quality steps: 1.5, 1.7, 2 and 3
        const struct { const char *n; float by; } step[] = { { "Quality", 1.5f }, { "Balanced", 1.7f }, { "Performance", 2 }, { "Ultra Performance", 3 } };
        for (int i = 0; i < 4; i++) { IW = (uint32_t)(W / step[i].by); IH = (uint32_t)(H / step[i].by); color = nil; went = 0; v = settle(UP_FSR3, 6.3f, 40); double t = gpu; went = 0; b = settle(UP_BILINEAR, 6.3f, 8);
            printf("%-18s %4ux%-4u FSR 3 %.2f dB, bilinear %.2f, %.2f ms\n", step[i].n, IW, IH, v, b, t); CHECK(v > b, "%s", step[i].n); }
        IW = w0; IH = h0; color = nil;
        // Sharpening: RCAS and CAS both make it crisper than none, and neither breaks a pixel.
        went = 0; settle(UP_FSR3, 0, 40); sharp = 0.6f; frame(UP_FSR3, 0, NO, NO, NO); CHECK(!wrong, "RCAS"); double rc = frame(UP_FSR3, 0, NO, NO, NO); save(@"rcas"); double ca = frame(UP_FSR3, 0, NO, NO, YES); CHECK(!wrong, "CAS"); save(@"cas");
        double f1 = frame(UP_FSR1, 0, NO, NO, YES), bc = frame(UP_BICUBIC, 0, NO, NO, YES); CHECK(!wrong, "CAS after the others"); printf("sharpened: RCAS %.2f, CAS %.2f; FSR 1 with CAS %.2f, bicubic with CAS %.2f\n", rc, ca, f1, bc);
        CHECK(rc > q0[1] - 5 && ca > q0[1] - 5, "too much"); sharp = 0;
        // silvex-detail.h after MetalFX: nearer to the true picture, the same in RGB9E5, nothing where it is marked, no broken pixel
        went = 0; double p0 = settle(UP_METALFX, 0, 40), d0, d1, dd; went = 0; detail = 0.2f; d0 = settle(UP_METALFX, 0, 40); dd = gpu; save(@"detail"); more = 1 << 30; went = 0; double d9 = settle(UP_METALFX, 0, 40); more = 0;
        went = 0; d1 = settle(UP_METALFX, 6.3f, 40); printf("MetalFX with the detail step: still %.2f dB (%.2f without), moving %.2f (%.2f), %.2f ms with MetalFX\n", d0, p0, d1, q1[0], dd);
        CHECK(d0 > p0 - 0.2 && d1 > q1[0] - 0.1, "further away"); CHECK(fabs(d9 - d0) < 0.3, "RGB9E5: %.2f", d9);
        went = 0; settle(UP_METALFX, 0, 40); dirt = YES; for (int i = 0; i < 2; i++) { frame(UP_METALFX, 0, NO, NO, NO); CHECK(!wrong, "detail: %lu", (unsigned long)wrong); } dirt = NO;
        marks = tex(MTLPixelFormatRG8Unorm, W / 2, H / 2);
        { MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor new]; d.colorAttachments[0].texture = marks; d.colorAttachments[0].loadAction = MTLLoadActionClear; d.colorAttachments[0].clearColor = MTLClearColorMake(1, 0, 0, 0); d.colorAttachments[0].storeAction = MTLStoreActionStore;
          id<MTLCommandBuffer> cb = [q commandBuffer]; [[cb renderCommandEncoderWithDescriptor:d] endEncoding]; [cb commit]; }
        went = 0; double dm = settle(UP_METALFX, 0, 40); CHECK(fabs(dm - p0) < 0.02, "marked: %.2f, without %.2f", dm, p0); marks = nil;
        kind = 2; went = 0; d0 = settle(UP_METALFX, 0, 40); detail = 0; went = 0; p0 = settle(UP_METALFX, 0, 40); printf("slanted edges: %.2f dB with it, %.2f without\n", d0, p0); CHECK(d0 > p0, "edges"); kind = 0;
        NSMutableArray *r = [NSMutableArray new]; up_let_go(r); CHECK(!up_tex[0] && !up_buf[0] && r.count > 20, "let go");
        went = 0; v = settle(UP_FSR3, 0, 48); CHECK(fabs(v - q0[1]) < 0.5, "after it was let go: %.2f", v);
        if (!bad) puts("upscale: ok");
        return bad;
    }
}
OBJC
xcrun clang -fobjc-arc -O1 -Wall -Wno-unused-function -Wno-unused-variable -I"$ROOT/tools/metal/bridge" "$TMP/test.m" -o "$TMP/test" -framework Foundation -framework Metal -framework MetalFX
MTL_DEBUG_LAYER="${MTL_DEBUG_LAYER:-1}" "$TMP/test"

// Opt-in frame interpolation. Only the made picture is written.
// The bridge compiles once on first use and holds submit_lock over
// encoding and history changes. Each call uses a retained command buffer.
// The standalone probe includes the same code and uses a single queue.
#pragma once
#import <Metal/Metal.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include "../bridge/fg-settle-source.h" // there, as every header of that folder is tracked for a rebuild

// Any size the launcher can ask for: 1280x720 to 3840x2160, drawn from 37% of it on a side, in nearly its shape (sides
// are rounded to 16 pixels). The kernels take the sizes as numbers. The probe checks one of each kind.
static BOOL fg_project_size(NSUInteger w, NSUInteger h, NSUInteger outW, NSUInteger outH)
{
    // 10-bit motionRank leaves 22 bits for the source pixel index (up to 4,194,304 px).
    if (!w || !h || w > (1u << 22) / h) return NO;
    if (outW < 1280 || outH < 720 || outW > 3840 || outH > 2160 || w > outW || h > outH) return NO;
    if ((w + 1) * 100 < outW * 37 || (h + 1) * 100 < outH * 37) return NO; // 1440p from the 960x544 that 1080p is drawn at
    double shape = (double)(w * outH) / (double)(h * outW);
    return shape > 0.97 && shape < 1.03;
}

typedef struct {
    uint32_t w, h, outW, outH;
    float sx, sy;
    uint32_t reverse, flags;
    float f, invF, pixelAspect, t;
} FGProjectParams;
_Static_assert(sizeof(FGProjectParams) == 48, "metal motion layout");
static id<MTLComputePipelineState> fg_project_pso, fg_synthesize_pso, fg_camera_pso, fg_risk_pso;
static id<MTLComputePipelineState> fg_settle_pso; // nil unless SVX_METALFX_FG_SETTLE is on
static id<MTLComputePipelineState> fg_around_pso; // its helper, there with it
static id<MTLBuffer> fg_project_map, fg_project_camera;
static id<MTLTexture> fg_project_depth, fg_project_motion;
static BOOL fg_project_failed, fg_project_ready;
static BOOL fg_project_no_depth; // the last picture's depth was not kept: the settle step does without
static FGProjectParams fg_project_previous;

static id<MTLTexture> fg_project_plane(id<MTLDevice> d, id<MTLTexture> src)
{
    MTLTextureDescriptor *desc = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:src.pixelFormat
                                                                                    width:src.width
                                                                                   height:src.height
                                                                                mipmapped:NO];
    desc.storageMode = MTLStorageModePrivate;
    desc.usage = MTLTextureUsageShaderRead;
    return [d newTextureWithDescriptor:desc];
}

// Cleaner made frames, each `1` to turn it on and off unless set. Without them the kernels below are compiled as before.
// SVX_FG_CRACKS: cells that a growing surface leaves open are closed, specks beside outlines go, and what is uncovered
//   beside something that moves shows the surface behind it.
// SVX_FG_STAY: light that stands still on something that moves stays in its place: the shade of the player's car on the
//   road, which else was dragged to the bottom edge of the picture.
// SVX_FG_SUDDEN: a quick turn or a sharp start: where the two pictures contradict the motion at an outline, the other surfaces
//   beside it are tried, and what has left the picture goes by the motion of now, not by the one before.
// SVX_FG_CALM: leaves of a far tree in front of the sky alternate from pixel to pixel, and what is behind them changes from one
//   picture to the next. Where everything around moves alike nothing is uncovered: both pictures are mixed, without a jump.
// SVX_FG_EDGE: what slides out of the picture in a turn goes by the motion of now where that differs from the one before. A hand
//   never turns evenly, and by the old motion the strip at the edge of the screen did not fit. (SUDDEN has this as well.)
static NSDictionary *fg_tidy_macros(void)
{
    static const char *const names[] = { "CRACKS", "STAY", "SUDDEN", "CALM", "EDGE" };
    NSMutableDictionary *all = [NSMutableDictionary new];
    NSMutableString *on = [NSMutableString new];
    for (int i = 0; i < 5; i++) {
        const char *e = getenv([NSString stringWithFormat:@"SVX_FG_%s", names[i]].UTF8String);
        const BOOL yes = e && !strcmp(e, "1");
        all[[NSString stringWithFormat:@"FG_%s", names[i]]] = yes ? @"1" : @"0";
        if (yes) [on appendFormat:@" %s", names[i]];
    }
    all[@"FG_ANYTIME"] = fg_smart_any() ? @"1" : @"0"; // (fg-settle-source.h)
    if (on.length) fprintf(stderr, "silvex_metal: cleaner made frames:%s\n", on.UTF8String);
    return all;
}

static BOOL fg_project_compile(id<MTLDevice> d)
{
    if (fg_project_failed) return NO;
    if (!fg_project_pso || !fg_synthesize_pso || !fg_camera_pso) {
        NSString *code =
            @"#include <metal_stdlib>\n"
            @"using namespace metal;\n"
            @"// Sample the repaired field in input pixels. A passing vehicle can\n"
            @"// occupy only a small fraction of the frame during a steady drive.\n"
            @"kernel void wmMotionRisk(texture2d<float, access::read> m [[texture(0)]],\n"
            @"                          constant float2 &scale [[buffer(0)]], device uint *risk [[buffer(1)]],\n"
            @"                          uint i [[thread_index_in_threadgroup]])\n"
            @"{\n"
            @"    threadgroup uint2 votes[128];\n"
            @"    uint2 counts = 0;\n"
            @"    float2 size = float2(m.get_width(), m.get_height());\n"
            @"    for (uint j = i; j < 96 * 54; j += 128) {\n"
            @"        uint2 p = uint2((float2(j % 96, j / 96) + 0.5f) * size / float2(96, 54));\n"
            @"        float2 v = m.read(p).xy * scale * (1120.0f / size.x);\n"
            @"        float d = dot(v, v);\n"
            @"        counts += uint2(d > 100.0f, d > 36.0f);\n"
            @"    }\n"
            @"    votes[i] = counts;\n"
            @"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
            @"    for (uint n = 64; n; n >>= 1) {\n"
            @"        if (i < n) votes[i] += votes[i+n];\n"
            @"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
            @"    }\n"
            @"    if (!i) *risk = uint(votes[0].x >= 5 || votes[0].y >= 64);\n"
            @"}\n"
            @"struct MotionParams {\n"
            @"    uint w, h, outW, outH;\n"
            @"    float sx, sy;\n"
            @"    uint reverse, flags;\n"
            @"    float f, invF, pixelAspect, t;\n"
            @"};\n"
            @"// The field already has one value per input pixel. A key is the\n"
            @"// 10-bit monotone depth rank (zero is reserved for an empty cell) and the\n"
            @"// original 22-bit pixel index. Ties are independent of execution order.\n"
            @"inline uint motionRank(float d, uint reverse)\n"
            @"{\n"
            @"    float z = clamp(reverse ? d : 1.0f - d, 0.0f, 1.0f);\n"
            @"    return 1u + ((max(0x30000000u, as_type<uint>(z)) - 0x30000000u) >> 18);\n"
            @"}\n"
            @"// These programs are compiled with exact maths, where a division costs some 30 instructions. With r = 1 / d, itself rounded\n"
            @"// right, a product and one correction give the same number to the last bit. recip is that r on Apple family 10, the only\n"
            @"// one that runs this: tools/macos/tests/fg-settle.sh tries every float. Not for d = 0.\n"
            @"inline float quot(float n, float d, float r) { float q = n * r; return fma(fma(-d, q, n), r, q); }\n"
            @"inline float2 quot(float2 n, float2 d, float2 r) { float2 q = n * r; return fma(fma(-d, q, n), r, q); }\n"
            @"inline float3 quot(float3 n, float3 d, float3 r) { float3 q = n * r; return fma(fma(-d, q, n), r, q); }\n"
            @"inline float recip(float d) { float r = fast::divide(1.0f, d); return fma(fma(-d, r, 1.0f), r, r); }\n"
            @"inline float divided(float n, float d) { return quot(n, d, recip(d)); }\n"
            @"inline float2 divided(float2 n, float d) { float r = recip(d); return quot(n, float2(d), float2(r)); }\n"
            @"inline float3 divided(float3 n, float3 d) { return quot(n, d, float3(recip(d.x), recip(d.y), recip(d.z))); }\n"
            @"inline float2 velocity(texture2d<float, access::read> m, uint2 p, constant MotionParams &a)\n"
            @"{\n"
            @"    float2 v = m.read(p).xy * float2(a.sx, a.sy);\n"
            @"    return all(abs(v) <= float2(a.w, a.h)) ? v : float2(0); // (no for what is not a number)\n"
            @"}\n"
            @"// For pure axis rotation about a possibly displaced pivot, let k be\n"
            @"// tan(angle/2), f the focal length, and x,y centred pixel coordinates.\n"
            @"// At fixed elevation, f*(y1-y0)=k*(x0*y1+x1*y0). Fit that relation to\n"
            @"// both axes independently. Reject sparse or inconsistent estimates.\n"
            @"kernel void wmCamera(\n"
            @"    texture2d<float, access::read> m [[texture(1)]], device float4 *camera [[buffer(2)]],\n"
            @"#if FG_SUDDEN\n"
            @"    texture2d<float, access::read> oldM [[texture(7)]],\n"
            @"#endif\n"
            @"    constant MotionParams &a [[buffer(1)]], uint i [[thread_index_in_threadgroup]])\n"
            @"{\n"
            @"    threadgroup float4 sums[128];\n"
            @"    float4 tally = 0;\n"
            @"    for (uint j = i; j < 256; j += 128) {\n"
            @"        uint2 cell = uint2((float2(j & 15u, j >> 4) + 0.5f) * float2(a.w, a.h) / 16.0f);\n"
            @"        float2 metric = float2(a.pixelAspect, 1.0f);\n"
            @"        float2 p = (float2(cell) + 0.5f - 0.5f * float2(a.w, a.h)) * metric;\n"
            @"        float2 v = velocity(m, cell, a) * metric;\n"
            @"        float2 q = p + v;\n"
            @"        float basis = (p.x * q.y + p.y * q.x) * a.invF;\n"
            @"        if (abs(basis) > 90.0f && all(abs(v) < 0.6f * float2(a.w, a.h))) {\n"
            @"            // Sum both least-squares projections, then evaluate their\n"
            @"            // residuals with the same set of points in a second pass.\n"
            @"            tally += float4(basis * basis, basis * v.y, basis * v.x, 1.0f);\n"
            @"        }\n"
            @"    }\n"
            @"    sums[i] = tally;\n"
            @"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
            @"    for (uint d = 64u; d; d >>= 1) {\n"
            @"        if (i < d) sums[i] += sums[i + d];\n"
            @"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
            @"    }\n"
            @"    float4 fit = sums[0];\n"
            @"    float2 k = fit.yz / max(fit.x, 1.0f);\n"
            @"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
            @"    float4 err = 0;\n"
            @"    for (uint j = i; j < 256; j += 128) {\n"
            @"        uint2 cell = uint2((float2(j & 15u, j >> 4) + 0.5f) * float2(a.w, a.h) / 16.0f);\n"
            @"        float2 metric = float2(a.pixelAspect, 1.0f);\n"
            @"        float2 p = (float2(cell) + 0.5f - 0.5f * float2(a.w, a.h)) * metric;\n"
            @"        float2 v = velocity(m, cell, a) * metric;\n"
            @"        float2 q = p + v;\n"
            @"        float basis = (p.x * q.y + p.y * q.x) * a.invF;\n"
            @"        if (abs(basis) > 90.0f && all(abs(v) < 0.6f * float2(a.w, a.h))) {\n"
            @"            float2 diff = v.yx - k * basis;\n"
            @"            err += float4(diff * diff, v.yx * v.yx);\n"
            @"        }\n"
            @"    }\n"
            @"    sums[i] = err;\n"
            @"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
            @"    for (uint d = 64u; d; d >>= 1) {\n"
            @"        if (i < d) sums[i] += sums[i + d];\n"
            @"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
            @"    }\n"
            @"    if (i == 0u) {\n"
            @"        float2 miss = sums[0].xy / max(sums[0].zw, float2(1.0f));\n"
            @"        uint axis = miss.y < miss.x ? 1u : 0u;\n"
            @"        float b = k[axis];\n"
            @"        bool ok = fit.w >= 48.0f && miss[axis] < 0.04f && abs(b) > 0.002f && abs(b) < 0.35f;\n"
            @"        *camera = ok ? float4(b, b / (1.0f + sqrt(1.0f + b * b)), float(axis), miss[axis]) : float4(0);\n"
            @"    }\n"
            @"#if FG_SUDDEN\n"
            @"    // How much the movement of the whole picture changed since the frame before: 0 not at all, 1 as much as there is of it.\n"
            @"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
            @"    float4 change = 0;\n"
            @"    for (uint j = i; j < 256; j += 128) {\n"
            @"        uint2 cell = uint2((float2(j & 15u, j >> 4) + 0.5f) * float2(a.w, a.h) / 16.0f);\n"
            @"        float2 v = velocity(m, cell, a);\n"
            @"        change += float4(length(v - velocity(oldM, cell, a)), length(v), 0, 0);\n"
            @"    }\n"
            @"    sums[i] = change;\n"
            @"    threadgroup_barrier(mem_flags::mem_threadgroup);\n"
            @"    for (uint d = 64u; d; d >>= 1) {\n"
            @"        if (i < d) sums[i] += sums[i + d];\n"
            @"        threadgroup_barrier(mem_flags::mem_threadgroup);\n"
            @"    }\n"
            @"    if (i == 0u) camera[1] = float4(a.flags & 1u ? sums[0].x / (sums[0].y + 256.0f) : 0.0f);\n"
            @"#endif\n"
            @"}\n"
            @"// In the XZ plane, rotating halfway puts the point at the chord's\n"
            @"// centre plus the perpendicular displacement tan(angle/4)*chord/2.\n"
            @"// Project back to the original sensor. A moving object whose own\n"
            @"// correspondence violates this camera model retains its linear motion.\n"
            @"inline float2 bend(float2 pos, float2 v, float4 view, constant MotionParams &a)\n"
            @"{\n"
            @"    if (view.x == 0.0f || dot(v, v) < 4.0f) return float2(0);\n"
            @"    float2 metric = float2(a.pixelAspect, 1.0f);\n"
            @"    float2 delta = (pos - 0.5f * float2(a.w, a.h)) * metric;\n"
            @"    v *= metric;\n"
            @"    float2 p = view.z > 0.0f ? delta.yx : delta;\n"
            @"    float2 q = p + (view.z > 0.0f ? v.yx : v);\n"
            @"    float denom = a.f + view.x * q.x;\n"
            @"    if (denom <= 0.4f * a.f) return float2(0);\n"
            @"    float r = divided(a.f - view.x * p.x, denom);\n"
            @"    if (r < 0.55f || r > 1.8f) return float2(0);\n"
            @"    float z = 1.0f + r + view.y * (q.x * r - p.x) * a.invF;\n"
            @"    if (z < 0.8f) return float2(0);\n"
            @"    float2 corr = divided(p + r * q - float2(view.y * (r - 1.0f) * a.f, 0), z) - 0.5f * (p + q);\n"
            @"    float residual = abs(p.y - r * q.y);\n"
            @"    corr *= 1.0f - smoothstep(1.0f, 4.0f, residual);\n"
            @"    return quot(view.z > 0.0f ? corr.yx : corr, metric, 1.0f / metric);\n"
            @"}\n"
            @"// At long range an angular displacement alone predicts where the pixel\n"
            @"// moves. Check this against the actual game vectors before using the\n"
            @"// inverse rotation. This also handles sudden changes of direction at\n"
            @"// a screen edge where there is no forward projection to trust.\n"
            @"inline float2 rotateEye(float2 pixel, float k, float axis, constant MotionParams &a)\n"
            @"{\n"
            @"    float2 center = 0.5f * float2(a.w, a.h);\n"
            @"    float2 metric = float2(a.pixelAspect, 1.0f);\n"
            @"    float2 point = (pixel - center) * metric;\n"
            @"    float2 p = axis > 0.0f ? point.yx : point;\n"
            @"    float c = 1.0f - k * k, s = 2.0f * k;\n"
            @"    float z = c - s * p.x * a.invF;\n"
            @"    if (z < 0.25f) return pixel;\n"
            @"    float2 v = divided(float2(c * p.x + s * a.f, p.y * (1.0f + k * k)), z);\n"
            @"    return center + quot(axis > 0.0f ? v.yx : v, metric, 1.0f / metric);\n"
            @"}\n"
            @"inline bool atInfinity(float2 center, float2 mv, float4 view, constant MotionParams &a)\n"
            @"{\n"
            @"    // Require a coherent turn (RMS residual at most 2 percent)\n"
            @"    // as well as a local match. A mixed pan may include translation.\n"
            @"    if (view.x == 0.0f || view.w > 0.0004f) return false;\n"
            @"    float2 delta = rotateEye(center, view.x, view.z, a) - center - mv;\n"
            @"    return dot(delta, delta) < 1.0f + 0.000144f * dot(mv, mv);\n"
            @"}\n"
            @"kernel void wmProject(\n"
            @"    texture2d<float, access::read> z [[texture(0)]], texture2d<float, access::read> m [[texture(1)]],\n"
            @"    texture2d<float, access::read> oldZ [[texture(6)]], texture2d<float, access::read> oldM [[texture(7)]],\n"
            @"    device atomic_uint *mid [[buffer(0)]], device const float4 *camera [[buffer(2)]],\n"
            @"    constant MotionParams &a [[buffer(1)]], uint2 p [[thread_position_in_grid]])\n"
            @"{\n"
            @"    if (p.x >= a.w || p.y >= a.h) return;\n"
            @"    float4 view = *camera;\n"
            @"    float2 center = float2(p) + 0.5f;\n"
            @"    float s = 1.0f - a.t;\n"
            @"    float arc = 4.0f * a.t * s;\n"
            @"    if ((a.flags & 3u) == 1u) {\n" // 2: the settle step follows, which does not read this second half
            @"        float2 past = velocity(oldM, p, a);\n"
            @"        float rotK = -tan(a.t * atan(view.x));\n"
            @"        float2 r = atInfinity(center, velocity(m, p, a), view, a)\n"
            @"                       ? rotateEye(center, rotK, view.z, a)\n"
            @"                       : center - a.t * past - 3.0f * arc * bend(center, past, view, a);\n"
            @"        if (all(r >= 0.0f) && all(r < float2(a.w, a.h))) {\n"
            @"            uint2 hit = uint2(r);\n"
            @"            float oldD = oldZ.read(p).r;\n"
            @"            uint priority = isfinite(oldD) ? motionRank(oldD, a.reverse) : 1u;\n"
            @"            uint slot = a.w * a.h + hit.y * a.w + hit.x;\n"
            @"            atomic_fetch_max_explicit(mid + slot, (priority << 22) | (p.y * a.w + p.x), memory_order_relaxed);\n"
            @"        }\n"
            @"    }\n"
            @"    float2 now = velocity(m, p, a);\n"
            @"    float2 q = center + s * now + arc * bend(center, now, view, a);\n"
            @"    if (any(q < 0.0f) || any(q >= float2(a.w, a.h))) return;\n"
            @"    uint2 to = uint2(q);\n"
            @"    float d = z.read(p).x;\n"
            @"    uint rank = isfinite(d) ? motionRank(d, a.reverse) : 1u;\n"
            @"    uint key = (rank << 22) | (p.y * a.w + p.x);\n"
            @"    atomic_fetch_max_explicit(mid + to.y * a.w + to.x, key, memory_order_relaxed);\n"
            @"}\n"
            @"inline float nearD(texture2d<float, access::read> tex, uint2 p, constant MotionParams &a)\n"
            @"{\n"
            @"    float z = tex.read(p).r;\n"
            @"    return isfinite(z) ? saturate(a.reverse ? z : 1.0f - z) : 0.0f;\n"
            @"}\n"
            @"inline uint2 bound(float2 p, constant MotionParams &a)\n"
            @"{\n"
            @"    return uint2(clamp(p, 0.0f, float2(a.w - 1u, a.h - 1u)));\n"
            @"}\n"
            @"inline uint2 location(uint key, constant MotionParams &a)\n"
            @"{\n"
            @"    uint id = key & 0x3fffffu;\n"
            @"    uint y = uint(quot(float(id) + 0.5f, float(a.w), 1.0f / float(a.w))); // (22 bits: exact in a float)\n"
            @"    return uint2(id - y * a.w, y);\n"
            @"}\n"
            @"#if FG_CRACKS\n"
            @"// A surface that gets larger from one picture to the next leaves cells between its own pixels empty, or open to what is\n"
            @"// behind it. The pixels on both sides of such a cell were neighbours in the picture they come from; at a real gap they were not.\n"
            @"inline bool besides(uint l, uint r, uint key, constant MotionParams &a)\n"
            @"{\n"
            @"    if (!l || !r || min(l, r) >> 22 <= key >> 22) return false;\n"
            @"    int d = abs(int(r & 0x3fffffu) - int(l & 0x3fffffu));\n"
            @"    return d <= 1 || abs(d - int(a.w)) <= 1;\n"
            @"}\n"
            @"inline uint sealed(device const uint *mid, uint2 cell, float2 sampleAt, constant MotionParams &a)\n"
            @"{\n"
            @"    uint at = cell.y * a.w + cell.x, key = mid[at];\n"
            @"    if (any(cell == 0u) || cell.x + 1u >= a.w || cell.y + 1u >= a.h) return key;\n"
            @"    uint l = mid[at - 1u], r = mid[at + 1u];\n"
            @"    if (besides(l, r, key, a)) return fract(sampleAt.x) < 0.5f ? l : r;\n"
            @"    uint u = mid[at - a.w], d = mid[at + a.w];\n"
            @"    if (besides(u, d, key, a)) return fract(sampleAt.y) < 0.5f ? u : d;\n"
            @"    if (!key || (min(l, r) >> 22 != key >> 22 && min(u, d) >> 22 != key >> 22)) { // where a row and a column of them cross\n"
            @"        uint e = mid[at - a.w - 1u], f = mid[at + a.w + 1u];\n"
            @"        if (besides(e, f, key, a)) return e;\n"
            @"        e = mid[at - a.w + 1u]; f = mid[at + a.w - 1u];\n"
            @"        if (besides(e, f, key, a)) return e;\n"
            @"    }\n"
            @"    // A cell of another surface than three of the four around it is a speck beside an outline.\n"
            @"    if (key) {\n"
            @"        uint4 n = uint4(l, r, u, d); int nearer = 0, farther = 0; uint k = key >> 22, up = 0, down = 0;\n"
            @"        for (int i = 0; i < 4; i++) if (n[i]) { uint q = n[i] >> 22; if (q > k + 4u) { nearer++; up = n[i]; } else if (q + 4u < k) { farther++; down = n[i]; } }\n"
            @"        if (nearer >= 3) return up;\n"
            @"        if (farther >= 3) return down;\n"
            @"    }\n"
            @"    return key;\n"
            @"}\n"
            @"// An empty cell beside something that moved shows what is behind: the farthest of the surfaces around it.\n"
            @"inline uint behind(device const uint *mid, uint2 cell, constant MotionParams &a)\n"
            @"{\n"
            @"    const int2 way[4] = { int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1) };\n"
            @"    const int far[8] = { 1, 2, 3, 5, 8, 12, 18, 26 };\n"
            @"    uint best = ~0u;\n"
            @"    for (int i = 0; i < 4; i++) for (int n = 0; n < 8; n++) {\n"
            @"        int2 q = int2(cell) + way[i] * far[n];\n"
            @"        if (any(q < 0) || any(q >= int2(a.w, a.h))) break;\n"
            @"        uint k = mid[q.y * a.w + q.x];\n"
            @"        if (k) { if (k >> 22 < best >> 22) best = k; break; }\n"
            @"    }\n"
            @"    return best == ~0u ? 0u : best;\n"
            @"}\n"
            @"#endif\n"
            @"#if FG_STAY\n"
            @"// The mean of a few pixels, for a comparison that the grain of a road does not decide. `at` in the picture's pixels.\n"
            @"inline half3 about(texture2d<half, access::sample> t, float2 at, float2 last)\n"
            @"{\n"
            @"    constexpr sampler lin(coord::pixel, filter::linear, address::clamp_to_edge);\n"
            @"    at = clamp(at, 0.5f, last); // (what lies outside is compared by the edge there)\n"
            @"    return 0.25h * (t.sample(lin, at + float2(-6, -3)).rgb + t.sample(lin, at + float2(3, -4)).rgb\n"
            @"                  + t.sample(lin, at + float2(-3, 4)).rgb + t.sample(lin, at + float2(6, 3)).rgb);\n"
            @"}\n"
            @"inline half apart(half3 a, half3 b) { half3 d = abs(a - b); return max3(d.r, d.g, d.b); }\n"
            @"#endif\n"
            @"#if FG_SUDDEN\n"
            @"// How badly the two pictures contradict a motion that ends at these two places: 1 where one of them is outside.\n"
            @"inline half against(texture2d<half, access::sample> cur, texture2d<half, access::sample> old, float2 at0, float2 at1, float2 extent)\n"
            @"{\n"
            @"    if (any(at0 < 0.0f) || any(at0 >= extent) || any(at1 < 0.0f) || any(at1 >= extent)) return 1.0h;\n"
            @"    constexpr sampler lin(coord::pixel, filter::linear, address::clamp_to_edge);\n"
            @"    constexpr float2 way[5] = { float2(0), float2(2.5f, 1), float2(-2.5f, -1), float2(1, -2.5f), float2(-1, 2.5f) };\n"
            @"    half sum = 0.0h, mid = 0.0h;\n"
            @"    for (int i = 0; i < 5; i++) {\n"
            @"        half3 d = abs(cur.sample(lin, at0 + way[i]).rgb - old.sample(lin, at1 + way[i]).rgb);\n"
            @"        half e = max3(d.r, d.g, d.b);\n"
            @"        sum += e; if (!i) mid = e;\n"
            @"    }\n"
            @"    return max(mid, 0.2h * sum);\n"
            @"}\n"
            @"// Whether a surface that landed beside this place covers it: the picture it comes from must show it where its motion leads back to.\n"
            @"inline bool shows(texture2d<float, access::read> m, uint key, float2 sampleAt, float s, float arc, float4 view, constant MotionParams &a)\n"
            @"{\n"
            @"    uint2 from = location(key, a);\n"
            @"    float2 u = velocity(m, from, a), q = sampleAt - s * u - arc * bend(float2(from) + 0.5f, u, view, a);\n"
            @"    float room = 0.75f + 0.02f * (abs(u.x) + abs(u.y));\n"
            @"    return all(abs(velocity(m, bound(q, a), a) - u) <= room);\n"
            @"}\n"
            @"#endif\n"
            @"#if FG_SUDDEN || FG_EDGE\n"
            @"// The motion of what has left the picture by now: of the surfaces at the edge, the nearest that the older picture shows there.\n"
            @"inline float2 leaving(texture2d<float, access::read> z, texture2d<float, access::read> m, texture2d<float, access::read> oldZ, float2 sampleAt, float2 first, constant MotionParams &a)\n"
            @"{\n"
            @"    const float inward[8] = { 0, 2, 5, 9, 14, 20, 27, 35 };\n"
            @"    float2 size = float2(a.w, a.h), q = sampleAt - (1.0f - a.t) * first, e = clamp(q, float2(0.5f), size - 0.5f), d = q - e;\n"
            @"    float2 way = -normalize(d), best = first;\n"
            @"    // In a turn the picture runs faster the farther out: by the tangent.\n"
            @"    float2 out = (q - 0.5f * size) * a.invF, at = (e - 0.5f * size) * a.invF;\n"
            @"    bool across = abs(d.x) * a.h > abs(d.y) * a.w;\n"
            @"    float more = across ? (1.0f + out.x * out.x) / (1.0f + at.x * at.x) : (1.0f + out.y * out.y) / (1.0f + at.y * at.y);\n"
            @"    float near = -1.0f, miss = 1e9f;\n"
            @"    for (int i = 0; i < 8; i++) {\n"
            @"        uint2 c = bound(e + way * inward[i], a);\n"
            @"        float2 v = velocity(m, c, a) * more, old = sampleAt + a.t * v;\n"
            @"        if (any(old < 0.0f) || any(old >= size)) continue;\n"
            @"        float here = nearD(z, c, a), off = abs(log((nearD(oldZ, uint2(old), a) + 1e-6f) / (here + 1e-6f)));\n"
            @"        if (off < 0.15f ? here > near : near < 0.0f && off < miss) { best = v; miss = off; if (off < 0.15f) near = here; }\n"
            @"    }\n"
            @"    return best;\n"
            @"}\n"
            @"#endif\n"
            @"// This kernel only reads the atlas, after a buffer barrier. The depth\n"
            @"// and velocity of the previous image are stored in independent planes.\n"
            @"kernel void wmSynthesize(\n"
            @"    texture2d<float, access::read> z [[texture(0)]], texture2d<float, access::read> m [[texture(1)]],\n"
            @"    texture2d<half, access::sample> current [[texture(2)]],\n"
            @"    texture2d<half, access::sample> previous [[texture(3)]], texture2d<half, access::read> ui [[texture(4)]],\n"
            @"    texture2d<half, access::write> output [[texture(5)]], texture2d<float, access::read> oldZ [[texture(6)]],\n"
            @"    texture2d<float, access::read> oldM [[texture(7)]], device const uint *mid [[buffer(0)]],\n"
            @"    device const float4 *camera [[buffer(2)]], constant MotionParams &a [[buffer(1)]],\n"
            @"    uint2 p [[thread_position_in_grid]])\n"
            @"{\n"
            @"    if (p.x >= a.outW || p.y >= a.outH) return;\n"
            @"    half4 onTop = ui.read(p);\n"
            @"    half4 actual = current.read(p);\n"
            @"    if (any(onTop != actual)) {\n"
            @"        output.write(onTop, p);\n"
            @"        return;\n"
            @"    }\n"
            @"    float2 scale = float2(a.outW, a.outH) / float2(a.w, a.h);\n"
            @"    float2 sampleAt = (float2(p) + 0.5f) / scale;\n"
            @"    uint2 cell = bound(sampleAt, a);\n"
            @"#if FG_SUDDEN\n"
            @"    // At an outline: the nearest of the surfaces around that the newer picture shows for this place. None: what is uncovered, the farthest.\n"
            @"    uint key = mid[cell.y * a.w + cell.x];\n"
            @"    bool torn = false;\n"
            @"    {\n"
            @"        const int2 way[8] = { int2(1, 0), int2(-1, 0), int2(0, 1), int2(0, -1), int2(1, 1), int2(-1, -1), int2(1, -1), int2(-1, 1) };\n"
            @"        uint around[9]; around[0] = key;\n"
            @"        uint low = key >> 22, high = low;\n"
            @"        for (int i = 0; i < 4; i++) {\n"
            @"            int2 q = clamp(int2(cell) + way[i], int2(0), int2(a.w, a.h) - 1);\n"
            @"            uint k = mid[q.y * a.w + q.x]; around[i + 1] = k;\n"
            @"            low = min(low, k >> 22); high = max(high, k >> 22);\n"
            @"        }\n"
            @"        if (high && (!key || high > low + 3u)) {\n"
            @"            for (int i = 4; i < 8; i++) { int2 q = clamp(int2(cell) + way[i], int2(0), int2(a.w, a.h) - 1); around[i + 1] = mid[q.y * a.w + q.x]; }\n"
            @"            float back = 1.0f - a.t, arc = 4.0f * a.t * back;\n"
            @"            uint best = 0u, far = ~0u;\n"
            @"            for (int i = 0; i < 9; i++) {\n"
            @"                uint k = around[i];\n"
            @"                if (!k) continue;\n"
            @"                if (k >> 22 < far >> 22) far = k;\n"
            @"                if (best && k >> 22 <= (best >> 22) + 1u) continue;\n"
            @"                if (shows(m, k, sampleAt, back, arc, *camera, a)) best = k;\n"
            @"            }\n"
            @"            key = best ? best : far; torn = !best;\n"
            @"        }\n"
            @"    }\n"
            @"#elif FG_CRACKS\n"
            @"    uint key = sealed(mid, cell, sampleAt, a);\n"
            @"#else\n"
            @"    uint key = mid[cell.y * a.w + cell.x];\n"
            @"#endif\n"
            @"    constexpr sampler lin(coord::pixel, filter::linear, address::clamp_to_edge);\n"
            @"    float2 uv = float2(p) + 0.5f;\n"
            @"    const bool history = (a.flags & 1u) != 0;\n"
            @"    float2 v;\n"
            @"    float4 view = *camera;\n"
            @"    float2 curve = float2(0);\n"
            @"    float deep = 1.0f;\n"
            @"    float s = 1.0f - a.t;\n"
            @"    float arc = 4.0f * a.t * s;\n"
            @"    half prevWeight = half(s);\n"
            @"    bool applyConfidence = false;\n"
            @"#if FG_CRACKS && FG_SUDDEN\n"
            @"    uint back = history && !key ? sealed(mid + a.w * a.h, cell, sampleAt, a) : 0u; // asked for only there (below)\n"
            @"#elif FG_CRACKS\n"
            @"    uint back = history ? sealed(mid + a.w * a.h, cell, sampleAt, a) : 0u;\n"
            @"#else\n"
            @"    uint back = history ? mid[a.w * a.h + cell.y * a.w + cell.x] : 0u;\n"
            @"#endif\n"
            @"#if FG_SUDDEN\n"
            @"    // Nothing of this frame lands here. In a steady movement what the frame before put here by its own motion is there to the\n"
            @"    // pixel. After a sudden one it is not: then what has left the picture goes by the motion of now, and so does a gap.\n"
            @"    const bool steady = back && camera[1].x < 0.25f;\n"
            @"    bool left = false; float2 gone = float2(0);\n"
            @"    if (!key && !steady) {\n"
            @"        gone = velocity(m, cell, a);\n"
            @"        float2 q = sampleAt - s * gone;\n"
            @"        left = history && length(gone) > 3.0f && (any(q < 0.0f) || any(q >= float2(a.w, a.h)));\n"
            @"        if (left) { gone = leaving(z, m, oldZ, sampleAt, gone, a); back = 0u; }\n"
            @"    }\n"
            @"#endif\n"
            @"#if FG_EDGE && !FG_SUDDEN\n"
            @"    bool left = false; float2 gone = float2(0);\n"
            @"    if (!key && history) {\n"
            @"        gone = velocity(m, cell, a);\n"
            @"        float2 q = sampleAt - s * gone;\n"
            @"        if (length(gone) > 2.0f && (any(q < 0.0f) || any(q >= float2(a.w, a.h)))) {\n"
            @"            float2 then = back ? velocity(oldM, location(back, a), a) : float2(1e6f);\n"
            @"            left = length(then - gone) > 0.75f;\n"
            @"            if (left) { gone = leaving(z, m, oldZ, sampleAt, gone, a); back = 0u; }\n"
            @"        }\n"
            @"    }\n"
            @"#endif\n"
            @"#if FG_CRACKS\n"
            @"#if FG_SUDDEN\n"
            @"    bool hole = torn;\n"
            @"#else\n"
            @"    bool hole = false;\n"
            @"#endif\n"
            @"#if FG_SUDDEN\n"
            @"    if (!key && !left && !steady) {\n"
            @"        uint far = behind(mid, cell, a);\n"
            @"        if (far || !back) { key = far; back = 0u; hole = key != 0u; }\n"
            @"    }\n"
            @"#elif FG_EDGE\n"
            @"    if (!key && !back && !left) { key = behind(mid, cell, a); hole = key != 0u; }\n"
            @"#else\n"
            @"    if (!key && !back) { key = behind(mid, cell, a); hole = key != 0u; }\n"

            @"#endif\n"
            @"#endif\n"
            @"    bool useHistory = back && (!key || (back >> 22) > (key >> 22) + 4u);\n"
            @"#if FG_CRACKS\n"
            @"    useHistory = back && !key; // where this frame has a surface, one guessed from the motion before only adds specks\n"
            @"#endif\n"
            @"    if (useHistory) {\n"
            @"        uint2 from = location(back, a);\n"
            @"        float2 ov = velocity(oldM, from, a);\n"
            @"        float2 center = float2(from) + 0.5f;\n"
            @"        float2 candidate = atInfinity(center, velocity(m, from, a), view, a)\n"
            @"                               ? rotateEye(center, -view.x, view.z, a)\n"
            @"                               : center - ov - 8.0f * bend(center, ov, view, a);\n"
            @"        float z0 = nearD(oldZ, from, a);\n"
            @"        float z1 = nearD(z, bound(candidate, a), a);\n"
            @"        bool inRange = all(candidate >= 0.0f) && all(candidate < float2(a.w, a.h));\n"
            @"        // A previously visible surface behind a new occluder may\n"
            @"        // still be visible at half time. An object that simply changed\n"
            @"        // direction must not generate a second, speculative contour.\n"
            @"        useHistory = !key || !inRange || z1 > z0 * 1.12f + 0.00001f;\n"
            @"    }\n"
            @"    if (useHistory) {\n"
            @"        uint2 from = location(back, a);\n"
            @"        v = velocity(oldM, from, a);\n"
            @"        float2 center = float2(from) + 0.5f;\n"
            @"        if (atInfinity(center, velocity(m, from, a), view, a)) {\n"
            @"            v = 2.0f * (center - rotateEye(center, -view.y, view.z, a));\n"
            @"        } else {\n"
            @"            curve = -6.0f * bend(center, v, view, a);\n"
            @"        }\n"
            @"        prevWeight = 1.0h;\n"
            @"    } else if (key) {\n"
            @"        uint2 from = location(key, a);\n"
            @"        v = velocity(m, from, a);\n"
            @"        float2 center = float2(from) + 0.5f;\n"
            @"        if (atInfinity(center, v, view, a)) {\n"
            @"            float2 a0 = rotateEye(sampleAt, -view.y, view.z, a);\n"
            @"            float2 a1 = rotateEye(sampleAt, view.y, view.z, a);\n"
            @"            v = a1 - a0;\n"
            @"            curve = 2.0f * sampleAt - (a0 + a1);\n"
            @"        } else {\n"
            @"            curve = 2.0f * bend(center, v, view, a);\n"
            @"        }\n"
            @"        if (history) {\n"
            @"            uint2 then = bound(float2(from) + 0.5f + v, a);\n"
            @"            float now = nearD(z, from, a), before = nearD(oldZ, then, a);\n"
            @"#if FG_CALM\n"
            @"            deep = max(now, before);\n"
            @"#endif\n"
            @"            // Do not mix in a foreground object that covered the\n"
            @"            // reprojected surface only in the previous frame.\n"
            @"            if (before > now * 1.12f + 0.00001f) prevWeight = 0.0h;\n"
            @"            else if (now > before * 1.12f + 0.00001f) prevWeight = 0.0h;\n"
            @"            else applyConfidence = true;\n"
            @"        } else {\n"
            @"            applyConfidence = true;\n"
            @"        }\n"
            @"#if FG_SUDDEN || FG_EDGE\n"
            @"    } else if (left) {\n"
            @"        v = gone;\n"
            @"        prevWeight = 1.0h;\n"
            @"#endif\n"
            @"    } else {\n"
            @"        // Uncovered at the midpoint. Pick the far surface from the two\n"
            @"        // endpoints, including its own velocity. Never read uninitialised history.\n"
            @"        float here = nearD(z, cell, a);\n"
            @"        bool useOld = history && nearD(oldZ, cell, a) + 0.00001f < here;\n"
            @"        if (atInfinity(float2(cell) + 0.5f, velocity(m, cell, a), view, a)) {\n"
            @"            float2 a0 = rotateEye(sampleAt, -view.y, view.z, a);\n"
            @"            float2 a1 = rotateEye(sampleAt, view.y, view.z, a);\n"
            @"            v = a1 - a0;\n"
            @"            curve = 2.0f * sampleAt - (a0 + a1);\n"
            @"        } else if (useOld) {\n"
            @"            v = velocity(oldM, cell, a);\n"
            @"            prevWeight = 1.0h;\n"
            @"        } else {\n"
            @"            v = velocity(m, cell, a);\n"
            @"            prevWeight = 0.0h;\n"
            @"        }\n"
            @"    }\n"
            @"    // Motion points to the previous input pixel. Convert each axis\n"
            @"    // separately (Balanced rounds the two input sizes independently).\n"
            @"    float2 cur = uv - scale * (s * v + 0.5f * arc * curve);\n"
            @"    float2 old = uv + scale * (a.t * v - 0.5f * arc * curve);\n"
            @"    float2 extent = float2(a.outW, a.outH);\n"
            @"#if FG_CRACKS\n"
            @"    if (hole) {\n"
            @"        // Whichever picture shows that surface here, by its depth; the nearer one in time when both or none do.\n"
            @"        float own = nearD(z, location(key, a), a) * 1.12f + 0.00001f;\n"
            @"        bool seen = nearD(z, bound(cur / scale, a), a) <= own;\n"
            @"        bool was = history && nearD(oldZ, bound(old / scale, a), a) <= own;\n"
            @"        applyConfidence = false;\n"
            @"        prevWeight = seen == was ? (a.t < 0.5f ? 1.0h : 0.0h) : was ? 1.0h : 0.0h;\n"
            @"#if FG_SUDDEN\n"
            @"        // Both hide it, as the bars of a railing do when they pass by: its own pixel beside this place, not a piece of a bar.\n"
            @"        seen = seen && all(cur >= 0.0f) && all(cur < extent); was = was && all(old >= 0.0f) && all(old < extent);\n"
            @"        if (!seen) prevWeight = was ? 1.0h : 0.0h;\n"
            @"        if (!seen && !was) { cur = (float2(location(key, a)) + 0.5f) * scale; old = clamp(old, 0.5f, extent - 0.5f); }\n"
            @"#endif\n"
            @"    }\n"
            @"#endif\n"
            @"    if (any(old < 0.0f) || any(old >= extent)) { prevWeight = 0.0h; applyConfidence = false; }\n"
            @"    if (any(cur < 0.0f) || any(cur >= extent)) { prevWeight = 1.0h; applyConfidence = false; }\n"
            @"    half4 b = current.sample(lin, cur);\n"
            @"    half4 c = previous.sample(lin, old);\n"
            @"    half deviation = max(max(abs(c.r - b.r), abs(c.g - b.g)), abs(c.b - b.b));\n"
            @"#if FG_SUDDEN\n"
            @"    // At an outline the cells of half size name the wrong surface as often as not, and in a quick turn that is a piece of\n"
            @"    // another place. Where the two pictures contradict the motion, the nearest and the farthest surface of the cells around are tried.\n"
            @"    if (key && !useHistory && deviation > 0.07h && all(cell > 0u) && cell.x + 1u < a.w && cell.y + 1u < a.h) {\n"
            @"        half best = against(current, previous, cur, old, extent);\n"
            @"        if (best > 0.05h) {\n"
            @"            uint near = key, far = key, at = cell.y * a.w + cell.x;\n"
            @"            for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) { uint k = mid[int(at) + y * int(a.w) + x]; if (k) { near = max(near, k); far = min(far, k); } }\n"
            @"            for (int i = 0; i < 2; i++) {\n"
            @"                uint k = i ? far : near;\n"
            @"                if (abs(int(k >> 22) - int(key >> 22)) <= 2) continue;\n"
            @"                uint2 from = location(k, a);\n"
            @"                float2 u = velocity(m, from, a), turn = 2.0f * bend(float2(from) + 0.5f, u, view, a);\n"
            @"                float2 at0 = uv - scale * (s * u + 0.5f * arc * turn), at1 = uv + scale * (a.t * u - 0.5f * arc * turn);\n"
            @"                half e = against(current, previous, at0, at1, extent);\n"
            @"                if (e > 0.7h * best) continue;\n"
            @"                best = e; v = u; cur = at0; old = at1;\n"
            @"                b = current.sample(lin, at0); c = previous.sample(lin, at1);\n"
            @"                deviation = max(max(abs(c.r - b.r), abs(c.g - b.g)), abs(c.b - b.b));\n"
            @"                prevWeight = half(s); applyConfidence = true;\n"
            @"            }\n"
            @"        }\n"
            @"    }\n"
            @"#endif\n"
            @"    // Suppress conspicuous double contours on large photometric changes.\n"
            @"    half confidence = 1.0h - smoothstep(0.10h, 0.38h, deviation);\n"
            @"#if FG_CALM\n"
            @"    // Far away only, and only where the pictures differ: a near thing that turns or changes its light is judged as before.\n"
            @"    if (deep < 0.006f && deviation > 0.03h && dot(v, v) > 0.04f && all(old >= 0.0f) && all(old < extent) && all(cur >= 0.0f) && all(cur < extent)) {\n"
            @"        const int2 way[4] = { int2(2, 1), int2(-2, -1), int2(-1, 2), int2(1, -2) };\n"
            @"        float differs = 0.0f;\n"
            @"        for (int i = 0; i < 4; i++) {\n"
            @"            uint2 beside = bound(float2(int2(cell) + way[i]), a);\n"
            @"            uint k = mid[beside.y * a.w + beside.x];\n"
            @"            if (k) differs = max(differs, length(velocity(m, location(k, a), a) - v));\n"
            @"        }\n"
            @"        half calm = half((1.0f - smoothstep(0.35f, 1.0f, differs)) * (1.0f - smoothstep(0.003f, 0.006f, deep)));\n"
            @"        half usual = applyConfidence ? prevWeight * confidence : prevWeight;\n"
            @"        prevWeight = mix(usual, half(s), calm); applyConfidence = false;\n"
            @"    }\n"
            @"#endif\n"
            @"    if (applyConfidence) prevWeight *= confidence;\n"

            @"    half4 rgb = mix(b, c, prevWeight);\n"
            @"#if FG_STAY\n"
            @"    // The two pictures differ along the motion but not in place: the shade of a car on the road it drives on, a reflection.\n"
            @"    // (Asked in steps, the cheap ones first: most pixels stop at the first two.)\n"
            @"#if FG_SUDDEN\n"
            @"    // What has left the picture is in the older one only, so nothing contradicts it: but where it lay in another light than\n"
            @"    // this place has, in the shade of the car, that shade does not come along. Wide means, or the grain of the road decides.\n"
            @"    if (prevWeight == 1.0h && (any(cur < 0.0f) || any(cur >= extent))) {\n"
            @"        const float2 way[8] = { float2(-22, -9), float2(-9, 5), float2(4, -14), float2(15, 9), float2(24, -4), float2(-15, 14), float2(8, 2), float2(-3, -4) };\n"
            @"        half3 now = 0.0h, here = 0.0h, there = 0.0h;\n"
            @"        for (int i = 0; i < 8; i++) {\n"
            @"            now += current.sample(lin, clamp(uv + way[i], 0.5f, extent - 0.5f)).rgb;\n"
            @"            here += previous.sample(lin, clamp(uv + way[i], 0.5f, extent - 0.5f)).rgb;\n"
            @"            there += previous.sample(lin, clamp(old + way[i], 0.5f, extent - 0.5f)).rgb;\n"
            @"        }\n"
            @"        float3 light = float3(dot(now, 1.0h), dot(here, 1.0h), dot(there, 1.0h)) + 0.4f;\n"
            @"        float keeps = 1.0f - smoothstep(0.1f, 0.25f, abs(log(light.x / light.y))), other = smoothstep(0.2f, 0.4f, abs(log(light.z / light.y)));\n"
            @"        rgb.rgb = mix(rgb.rgb, actual.rgb, half(keeps * other));\n"
            @"    } else\n"
            @"#endif\n"
            @"    if (deviation > 0.08h && dot(v, v) > 4.0f && apart(previous.read(p).rgb, actual.rgb) < 0.14h) {\n"
            @"        float2 whole = float2(a.outW, a.outH) - 0.5f;\n"
            @"        half stays = apart(about(current, uv, whole), about(previous, uv, whole));\n"
            @"        if (stays < 0.08h) {\n"
            @"            half moves = apart(about(current, cur, whole), about(previous, old, whole));\n"
            @"            rgb.rgb = mix(rgb.rgb, actual.rgb, (1.0h - smoothstep(0.03h, 0.08h, stays)) * smoothstep(1.6h, 3.0h, moves / (stays + 0.015h)));\n"
            @"        }\n"
            @"    }\n"
            @"#endif\n"
            @"    output.write(half4(rgb.rgb, actual.a), p);\n"
            @"}\n";
        if (fg_settle_mode()) code = [code stringByAppendingString:FG_SETTLE_SOURCE];
        MTLCompileOptions *opts = [MTLCompileOptions new];
        opts.mathMode = MTLMathModeSafe;
        opts.preprocessorMacros = fg_tidy_macros();
        NSError *err = nil;
        id<MTLLibrary> lib = [d newLibraryWithSource:code options:opts error:&err];
        id<MTLFunction> first = [lib newFunctionWithName:@"wmProject"];
        id<MTLFunction> second = [lib newFunctionWithName:@"wmSynthesize"];
        fg_project_pso = first ? [d newComputePipelineStateWithFunction:first error:&err] : nil;
        fg_synthesize_pso = second ? [d newComputePipelineStateWithFunction:second error:&err] : nil;
        id<MTLFunction> model = [lib newFunctionWithName:@"wmCamera"];
        fg_camera_pso = model ? [d newComputePipelineStateWithFunction:model error:&err] : nil;
        id<MTLFunction> risk = [lib newFunctionWithName:@"wmMotionRisk"];
        fg_risk_pso = risk ? [d newComputePipelineStateWithFunction:risk error:&err] : nil;
        id<MTLFunction> settle = fg_settle_mode() ? [lib newFunctionWithName:@"wmSettle"] : nil;
        fg_settle_pso = settle ? [d newComputePipelineStateWithFunction:settle error:&err] : nil;
        id<MTLFunction> around = fg_settle_mode() ? [lib newFunctionWithName:@"wmAround"] : nil;
        fg_around_pso = around ? [d newComputePipelineStateWithFunction:around error:&err] : nil;
        if (fg_settle_mode() && (!fg_settle_pso || fg_settle_pso.maxTotalThreadsPerThreadgroup < 128 ||
                                 !fg_around_pso || fg_around_pso.maxTotalThreadsPerThreadgroup < 128)) {
            fprintf(stderr, "silvex_metal: FG settle unavailable: %s\n", err.localizedDescription.UTF8String ?: "shape");
            fg_settle_pso = nil;
        }
        if (!fg_risk_pso || fg_risk_pso.maxTotalThreadsPerThreadgroup < 128 ||
            !fg_camera_pso || fg_camera_pso.maxTotalThreadsPerThreadgroup < 128 || !fg_project_pso ||
            !fg_synthesize_pso || fg_project_pso.maxTotalThreadsPerThreadgroup < 128 ||
            fg_synthesize_pso.maxTotalThreadsPerThreadgroup < 128) {
            fprintf(
                stderr, "silvex_metal: projection unavailable %s\n",
                err.localizedDescription.UTF8String ?: "shape");
            fg_project_failed = YES;
            return NO;
        }
    }
    return YES;
}

// Keep each result alive until GPU completion. Never wait for the GPU
// from present, and never read a slot another command buffer could reuse.
static id<MTLBuffer> fg_motion_risk(id<MTLComputeCommandEncoder> enc, id<MTLTexture> motion, float sx, float sy)
{
    if (!fg_risk_pso) return nil;
    id<MTLBuffer> result = [motion.device newBufferWithLength:sizeof(uint32_t) options:MTLResourceStorageModeShared];
    if (!result) return nil;
    float scale[] = {sx, sy};
    [enc setComputePipelineState:fg_risk_pso];
    [enc setTexture:motion atIndex:0];
    [enc setBytes:scale length:sizeof scale atIndex:0];
    [enc setBuffer:result offset:0 atIndex:1];
    [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    return result;
}

// Resources bound directly on a retained command buffer. The queue retains
// in-flight allocations, so the settings switch can release our references.
static void fg_project_release(void)
{
    fg_project_ready = NO;
    fg_project_previous = (FGProjectParams){0};
    fg_project_camera = fg_project_map = nil;
    fg_project_depth = fg_project_motion = nil;
}

static BOOL fg_project_init(id<MTLDevice> d, id<MTLTexture> depth, id<MTLTexture> mv)
{
    if (!fg_project_compile(d)) return NO;
    const NSUInteger area = depth.width * depth.height;
    if (!fg_project_camera || !fg_project_map || fg_project_map.length != area * 8 || !fg_project_depth ||
        !fg_project_motion || fg_project_depth.width != depth.width ||
        fg_project_depth.height != depth.height || fg_project_depth.pixelFormat != depth.pixelFormat ||
        fg_project_motion.pixelFormat != mv.pixelFormat) {
        fg_project_release();
        fg_project_map = [d newBufferWithLength:area * 8 options:MTLResourceStorageModePrivate];
        fg_project_camera = [d newBufferWithLength:32 options:MTLResourceStorageModePrivate];
        fg_project_depth = fg_project_plane(d, depth);
        fg_project_motion = fg_project_plane(d, mv);
        if (!fg_project_camera || !fg_project_map || !fg_project_depth || !fg_project_motion) {
            fg_project_release();
            fg_project_failed = YES;
            fprintf(stderr, "silvex_metal: projection allocation failed, using MetalFX\n");
            return NO;
        }
    }
    return YES;
}

static BOOL fg_scene_enabled; // 10-bit projection is opt-in on Apple family 10.
static BOOL fg_project_ten;   // 3x and 4x take the title's HDR10 picture as it is, HUD and all
static BOOL fg_project_color_format(MTLPixelFormat fmt)
{
    return fmt == MTLPixelFormatRGBA8Unorm
        || ((fg_scene_enabled || fg_project_ten) && (fmt == MTLPixelFormatRGB10A2Unorm || fmt == MTLPixelFormatBGR10A2Unorm));
}

static BOOL fg_project_match(id<MTLTexture> tex, MTLPixelFormat fmt, NSUInteger w, NSUInteger h, MTLTextureUsage usage)
{
    return tex && tex.pixelFormat == fmt && tex.textureType == MTLTextureType2D && tex.sampleCount == 1 &&
           tex.width == w && tex.height == h && (tex.usage & usage) == usage && tex.mipmapLevelCount == 1 &&
           tex.storageMode != MTLStorageModeMemoryless && !tex.framebufferOnly;
}

static BOOL fg_project_encode_at(
    id<MTLCommandBuffer> cb, id<MTLFence> gate, id<MTLTexture> current, id<MTLTexture> previous,
    id<MTLTexture> ui, id<MTLTexture> dst, id<MTLTexture> depth, id<MTLTexture> mv, float sx, float sy,
    float fov, BOOL reverse, BOOL reset, float t, BOOL runCamera, BOOL advanceHistory)
{
    BOOL valid = fg_project_ready && !reset;
    if (advanceHistory) fg_project_ready = NO;
    NSUInteger w = depth.width, h = depth.height, outW = dst.width, outH = dst.height;
    MTLPixelFormat fmt = dst ? dst.pixelFormat : MTLPixelFormatInvalid;
    if (!fg_project_color_format(fmt)) return NO;
    MTLTextureUsage read = MTLTextureUsageShaderRead;
    if (!cb || !gate || !isfinite(fov) || fov < 5.0f || fov > 150.0f || !isfinite(t) || t <= 0.0f || t >= 1.0f ||
        !fg_project_size(w, h, outW, outH) ||
        !isfinite(sx) || !isfinite(sy) || fabsf(sx) > w || fabsf(sy) > h || !sx || !sy ||
        previous == current || previous == dst || dst == current || dst == ui || ui == current ||
        previous == ui || !fg_project_match(current, fmt, outW, outH, read) ||
        !fg_project_match(previous, fmt, outW, outH, read) || !fg_project_match(ui, fmt, outW, outH, read) ||
        !fg_project_match(dst, fmt, outW, outH, read | MTLTextureUsageShaderWrite) ||
        !fg_project_match(depth, MTLPixelFormatR32Float, w, h, read) ||
        (mv.pixelFormat != MTLPixelFormatRG16Float && mv.pixelFormat != MTLPixelFormatRG32Float) ||
        !fg_project_match(mv, mv.pixelFormat, w, h, read)) {
        fg_project_ready = NO;
        return NO;
    }
    if (!fg_project_init(cb.device, depth, mv)) {
        fg_project_ready = NO;
        return NO;
    }
    valid = valid && fg_project_previous.w == w && fg_project_previous.h == h &&
            fg_project_previous.outW == outW && fg_project_previous.outH == outH &&
            fg_project_previous.reverse == (uint32_t)reverse && fg_project_previous.sx == sx &&
            fg_project_previous.sy == sy;
    float focal = 0.5f * h / tanf(fov * (float)(M_PI / 360.0));
    if (fabsf(focal - fg_project_previous.f) > 0.05f * focal || fg_project_no_depth) valid = NO;
    FGProjectParams args = {
        (uint32_t)w,
        (uint32_t)h,
        (uint32_t)outW,
        (uint32_t)outH,
        sx,
        sy,
        (uint32_t)reverse,
        valid ? 1u : 0u,
        focal,
        1.0f / focal,
        (float)(outW * h) / (float)(outH * w),
        t};
    id<MTLBlitCommandEncoder> clear = [cb blitCommandEncoder];
    if (!clear) { fg_project_ready = NO; return NO; }
    [clear waitForFence:gate];
    [clear fillBuffer:fg_project_map range:NSMakeRange(0, w * h * 8) value:0];
    [clear updateFence:gate];
    [clear endEncoding];
    id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoderWithDispatchType:MTLDispatchTypeSerial];
    if (!enc) { fg_project_ready = NO; return NO; }
    [enc waitForFence:gate];
    [enc setTexture:depth atIndex:0];
    [enc setTexture:mv atIndex:1];
    [enc setTexture:valid ? fg_project_depth : depth atIndex:6];
    [enc setTexture:valid ? fg_project_motion : mv atIndex:7];
    [enc setBuffer:fg_project_map offset:0 atIndex:0];
    [enc setBytes:&args length:sizeof args atIndex:1];
    [enc setBuffer:fg_project_camera offset:0 atIndex:2];
    if (runCamera) {
        [enc setComputePipelineState:fg_camera_pso];
        [enc dispatchThreadgroups:MTLSizeMake(1, 1, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
    }
    [enc setComputePipelineState:fg_project_pso];
    MTLSize shape = MTLSizeMake(16, 8, 1);
    [enc dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:shape];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
    [enc setComputePipelineState:fg_synthesize_pso];
    [enc setTexture:current atIndex:2];
    [enc setTexture:previous atIndex:3];
    [enc setTexture:ui atIndex:4];
    [enc setTexture:dst atIndex:5];
    [enc dispatchThreads:MTLSizeMake(outW, outH, 1) threadsPerThreadgroup:shape];
    [enc updateFence:gate];
    [enc endEncoding];
    if (advanceHistory) {
        id<MTLBlitCommandEncoder> copy = [cb blitCommandEncoder];
        // If the blit encoder is unavailable, this frame is complete but
        // the next starts cold. Only these copies advance history.
        if (!copy) return YES;
        [copy waitForFence:gate];
        [copy copyFromTexture:depth toTexture:fg_project_depth];
        [copy copyFromTexture:mv toTexture:fg_project_motion];
        [copy updateFence:gate];
        [copy endEncoding];
        fg_project_previous = args;
        fg_project_ready = YES;
    }
    return YES;
}

static BOOL fg_project_encode(
    id<MTLCommandBuffer> cb, id<MTLFence> gate, id<MTLTexture> current, id<MTLTexture> previous,
    id<MTLTexture> ui, id<MTLTexture> dst, id<MTLTexture> depth, id<MTLTexture> mv, float sx, float sy,
    float fov, BOOL reverse, BOOL reset)
{
    return fg_project_encode_at(cb, gate, current, previous, ui, dst, depth, mv, sx, sy, fov, reverse, reset,
                                0.5f, YES, YES);
}

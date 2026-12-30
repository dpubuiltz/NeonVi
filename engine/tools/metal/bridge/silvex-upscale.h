// SPDX-License-Identifier: GPL-3.0-or-later AND MIT
// Other ways to make the real frame's full-size picture than MetalFX, chosen while the game runs.
//
//   fsr3      AMD FSR 3.1.4's temporal upscaler: colour, depth, motion, exposure (the title's or its own), reactive mask
//   fsr1      AMD FSR 1: this frame alone, along its edges (EASU)
//   bicubic   Catmull-Rom over 4x4 rendered pixels, held within the nearest four
//   bilinear  four pixels
//   metalfx   not here: the engine's own path, as before
//
// `SILVEX_UPSCALER=<name>` is what a run starts with, `up=<name>` in SILVEX_LIVE's file changes it within a second
// (silvex-live.h). `SILVEX_CAS=1` / `cas=1` puts AMD's CAS after whichever is in use, MetalFX too, in place of its own sharpening
// (RCAS after fsr3 and fsr1).
//
// Where it stands in a frame. The title calls its upscaler once in every real frame; the engine records that as
// K_TEMPORAL_UPSCALE, and mtl4-cmd-submit.h asks up_plan_make() for the passes in the title's own command buffer:
//
//   the title's render -> [HAND-OFF 1: up_plan_make, out: the title's own full-size texture] -> its bloom, text and tone
//   -> [HAND-OFF 2: present(): the real frame takes its screen texture first] -> [HAND-OFF 3: predictions, from that picture]
//
// So the real frame that is shown and the one the made frames start from are both already upscaled, and nothing after
// hand-off 1 knows which method it was: present(), fg-ahead.h, fg-line.h and fg-multi.h are as they were.
//
// Which frame generation is in use: always the engine's own (fg-ahead.h every 25 ms after a real frame, or fg-multi.h between
// two). FSR 3's frame generation is left out on purpose: it makes the picture between two real frames, so the newer one has to
// wait for it, which is the 43 ms that fg-ahead.h took away.
//
// The shaders are written for Metal from AMD's FidelityFX SDK 1.1.4 (ffx_fsr3upscaler_*.h, ffx_fsr1.h, ffx_cas.h):
//   Copyright (C) 2024 Advanced Micro Devices, Inc. MIT licence, the whole text is in NOTICE.
// Changed from AMD's: the two chains of smaller pictures are made without SPD (only what is read is kept, the frame's mean light
// comes from tiles); the reconstructed depth is a buffer, as Metal textures had no atomics on every Mac; a new scene takes its
// own exposure at once; the whole gathering is done in tone mapped colour, not only its last mix, or bright pixels eat thin dark
// lines (1.9 dB nearer to the true picture still, 0.7 moving, tests/upscale.sh); sharpening works on the tone mapped colour, as the title's picture has no upper end; what is not a
// number is taken as black, or one such pixel would stay in the history for good.
#pragma once
#include <simd/simd.h>
#include "silvex-live.h"
#include "silvex-detail.h"

enum { UP_METALFX, UP_FSR3, UP_FSR1, UP_BICUBIC, UP_BILINEAR };

static int up_mode(void)
{
    silvex_live_watch();
    static int start = -2;
    if (start == -2) { int n = up_named(getenv("SILVEX_UPSCALER")); start = n < 0 ? UP_METALFX : n; }
    int live = atomic_load(&silvex_live_up);
    return live ? live - 1 : start;
}

static BOOL up_cas(void)
{
    static int start = -1;
    if (start < 0) { const char *e = getenv("SILVEX_CAS"); start = e && !strcmp(e, "1"); }
    int live = atomic_load(&silvex_live_cas);
    return live ? live - 1 : start;
}

static BOOL up_detail(void)
{
    static int start = -1;
    if (start < 0) { const char *e = getenv("SILVEX_FINE_DETAIL"); start = e && !strcmp(e, "1"); }
    int live = atomic_load(&silvex_live_detail);
    return live ? live - 1 : start;
}

static NSString *const UP_SOURCE = @R"METAL(
#include <metal_stdlib>
using namespace metal;
// `room`: the size of the textures that hold a rendered picture; the title may render less than that (dynamic resolution).
struct Up {
    float2 in, in_was, out, out_was, room, jitter, jitter_was, mv, mv_cancel, view;
    float phases, dt, pre, frame, sharp; uint flags, method, pad;
};
constant uint REVERSED = 1, WIDE_MV = 2, AUTO = 4, REACTIVE = 8, FRESH = 16, EXPOSED = 32, DEPTH = 64, PACKS = 128, CAS = 256;
constant float TINY = 6.10e-05f, HUGE16 = 65504.0f;
constexpr sampler ls(coord::normalized, filter::linear, address::clamp_to_edge);

static float3 clean(float3 v) { return fmin(fmax(v, 0.0f), HUGE16); } // fmax gives 0 for what is not a number
static float lum(float3 c) { return dot(c, float3(0.2126f, 0.7152f, 0.0722f)); }
static float3 ycc(float3 c) { return float3(0.25f*c.r + 0.5f*c.g + 0.25f*c.b, 0.5f*c.r - 0.5f*c.b, -0.25f*c.r + 0.5f*c.g - 0.25f*c.b); }
static float3 rgb(float3 c) { return float3(c.x + c.y - c.z, c.x + c.z, c.x - c.y - c.z); }
static float3 tone(float3 c) { return c / (max(max(0.0f, c.r), max(c.g, c.b)) + 1.0f); }
static float3 untone(float3 c) { return c / max(TINY, 1.0f - max(c.r, max(c.g, c.b))); }
static float ratio(float a, float b, float none = 0.0f) { float m = max(a, b); return m != 0.0f ? min(a, b) / m : none; }
static bool inside(float2 uv) { return all(uv >= 0.0f) && all(uv <= 1.0f); }
static bool on(int2 p, float2 size) { return all(p >= 0) && all(p < int2(size)); }
static uint2 held(int2 p, float2 size) { return uint2(clamp(p, int2(0), int2(size) - 1)); }
static float2 held_uv(float2 uv, float2 size, float2 room) { return clamp(uv * size, float2(0.5f), size - 0.5f) / room; }
static float speed(float2 mv) { return length(mv * float2(3840.0f, 2160.0f)); }
static float away(constant Up &c, float d) { return c.view.y / (d - c.view.x); }
static float2 half_in(constant Up &c) { return floor(c.in * 0.5f); }
static uint pack9(float3 v) {
    float3 c = fmin(fmax(v, 0.0f), 65408.0f); float m = max(c.r, max(c.g, c.b));
    int e = max(-16, m > 0.0f ? int(floor(log2(m))) : -16) + 16; float d = exp2(float(e - 24));
    if (int(floor(m / d + 0.5f)) == 512) { d *= 2.0f; e++; }
    uint3 q = min(uint3(511u), uint3(floor(c / d + 0.5f)));
    return q.r | (q.g << 9u) | (q.b << 18u) | (uint(clamp(e, 0, 31)) << 27u);
}
struct Four { int2 base; float w[4]; };
static Four four(float2 uv, float2 size) {
    float2 p = uv * size - 0.5f, f = fract(p);
    return { int2(floor(p)), { (1-f.x)*(1-f.y), f.x*(1-f.y), (1-f.x)*f.y, f.x*f.y } };
}
constant int2 AT4[4] = { int2(0,0), int2(1,0), int2(0,1), int2(1,1) };

// Before anything else: nothing has been thrown into the last frame yet.
kernel void fsr3_clear(constant Up &c [[buffer(0)]], device uint *was [[buffer(1)]], uint i [[thread_position_in_grid]]) {
    if (i < uint(c.in.x * c.in.y)) was[i] = c.flags & REVERSED ? 0u : as_type<uint>(1.0f);
}
kernel void fsr3_clear_locks(constant Up &c [[buffer(0)]], texture2d<float, access::write> locks [[texture(0)]], uint2 g [[thread_position_in_grid]]) {
    if (all(float2(g) < c.out)) locks.write(0.0f, g);
}

// 1. The nearest depth of 3x3 and its motion, where that stood in the last frame, and the brightness.
kernel void fsr3_inputs(constant Up &c [[buffer(0)]], device atomic_uint *was [[buffer(1)]],
    texture2d<float> color [[texture(0)]], texture2d<float> depth_r [[texture(1)]], depth2d<float> depth_d [[texture(2)]], texture2d<float> motion [[texture(3)]],
    texture2d<float, access::write> mv_out [[texture(4)]], texture2d<float, access::write> near_out [[texture(5)]],
    texture2d<float, access::write> far_out [[texture(6)]], texture2d<float, access::write> luma_out [[texture(7)]], uint2 g [[thread_position_in_grid]]) {
    if (any(float2(g) >= c.in)) return;
    const bool rev = c.flags & REVERSED, isd = c.flags & DEPTH;
    const int2 o[9] = { int2(0,0), int2(1,0), int2(0,1), int2(0,-1), int2(-1,0), int2(-1,1), int2(1,1), int2(-1,-1), int2(1,-1) };
    int2 at = int2(g);
    float near = 0.0f, mid = 0.0f;
    for (int i = 0; i < 9; i++) {
        int2 p = int2(g) + o[i];
        if (!on(p, c.in)) continue;
        float d = isd ? depth_d.read(uint2(p)) : depth_r.read(uint2(p)).x;
        if (i == 0) near = mid = d;
        else if (rev ? d > near : d < near) { near = d; at = p; }
    }
    if (c.flags & WIDE_MV) at = int2(held(int2(floor((float2(at) + 0.5f - c.jitter) / c.in * c.out)), c.out));
    float2 mv = motion.read(uint2(at)).xy * c.mv - c.mv_cancel;
    mv = clamp(select(float2(0.0f), mv, abs(mv) < 1e4f), -4.0f, 4.0f);
    float metres = min(away(c, near), HUGE16);
    float2 thrown = speed(mv) > mix(0.25f, 0.75f, saturate(metres / 100.0f)) ? mv : float2(0.0f);
    Four f = four((float2(g) + 0.5f) / c.in + thrown, c.in);
    for (int i = 0; i < 4; i++) {
        int2 p = f.base + AT4[i];
        if (f.w[i] <= TINY * 10.0f || !on(p, c.in)) continue;
        device atomic_uint *cell = was + uint(p.y) * uint(c.in.x) + uint(p.x);
        if (rev) atomic_fetch_max_explicit(cell, as_type<uint>(near), memory_order_relaxed);
        else atomic_fetch_min_explicit(cell, as_type<uint>(near), memory_order_relaxed);
    }
    mv_out.write(float4(mv, 0, 0), g);
    near_out.write(near, g);
    far_out.write(min(away(c, mid), HUGE16), g); // AMD's "farthest" is the middle one too: it only ever changes to a farther one behind a nearer
    luma_out.write(lum(clean(color.read(g).rgb)), g);
}

// 2. The far depth at half size, and the light of the whole frame: the title's exposure, or one from the mean brightness.
kernel void fsr3_half(constant Up &c [[buffer(0)]], texture2d<float> far [[texture(0)]], texture2d<float, access::write> out [[texture(1)]], uint2 g [[thread_position_in_grid]]) {
    if (any(float2(g) >= ceil(c.in * 0.5f))) return;
    float s = 0.0f;
    for (int i = 0; i < 4; i++) s += far.read(held(int2(g) * 2 + AT4[i], c.in)).x;
    out.write(s * 0.25f, g);
}
kernel void fsr3_tiles(constant Up &c [[buffer(0)]], device float2 *tiles [[buffer(1)]], texture2d<float> luma [[texture(0)]], uint2 g [[thread_position_in_grid]]) {
    uint2 n = uint2(ceil(c.in / 32.0f));
    if (any(g >= n)) return;
    float2 s = 0.0f;
    for (uint y = 0; y < 32; y += 2) for (uint x = 0; x < 32; x += 2) {
        uint2 p = g * 32 + uint2(x, y);
        if (all(float2(p) < c.in)) s += float2(max(TINY, log(max(luma.read(p).x, 1e-12f))), 1.0f);
    }
    tiles[g.y * n.x + g.x] = s;
}
kernel void fsr3_light(constant Up &c [[buffer(0)]], device float2 *tiles [[buffer(1)]], device float4 *light [[buffer(2)]], texture2d<float> given [[texture(0)]], uint i [[thread_position_in_grid]]) {
    if (i) return;
    float e = 1.0f, mean = light->y;
    if (c.flags & AUTO) {
        uint2 n = uint2(ceil(c.in / 32.0f));
        float2 s = 0.0f;
        for (uint k = 0; k < n.x * n.y; k++) s += tiles[k];
        float now = s.x / max(s.y, 1.0f);
        mean = c.flags & FRESH ? now : max(0.0f, mean + (now - mean) * (1.0f - exp(-c.dt)));
        e = 1.0f / (78.0f / (0.65f * 100.0f) * (exp(mean) * 100.0f / 12.5f));
    } else if (c.flags & EXPOSED) e = given.read(uint2(0)).x;
    if (!(e > 3.0517578e-5f && e < 1e6f)) e = 1.0f;
    *light = float4(e, mean, 0, 0);
}

// 3. Has the light on a thing changed since the last frame? Five pixels here against five there, then at 1/2, 1/4 and 1/8 size.
struct Five { float v[5]; };
static void swap(thread Five &s, int i, int j) { float t = min(s.v[i], s.v[j]); s.v[j] = max(s.v[i], s.v[j]); s.v[i] = t; }
static void sort(thread Five &s) { swap(s,0,3); swap(s,1,4); swap(s,0,2); swap(s,1,3); swap(s,0,1); swap(s,2,4); swap(s,1,2); swap(s,3,4); swap(s,2,3); }
constant int2 AT5[5] = { int2(0,0), int2(-1,0), int2(1,0), int2(0,-1), int2(0,1) };
static float differ(thread Five &a, thread Five &b) {
    sort(a); sort(b);
    if (min(a.v[4], b.v[4]) <= 1.175494351e-38f) return 0.0f;
    float least = HUGE16 - 1.0f;
    int i = 0, j = 0;
    for (int k = 0; k < 5; k++) {
        float x = a.v[i], y = b.v[j], d = x - y;
        if (abs(d) <= TINY) return 0.0f; // one pair alike: nothing has changed
        d = sign(d) * (1.0f - ratio(x, y));
        if (abs(d) < abs(least)) least = d;
        if (x < y) i++; else j++;
    }
    return least < HUGE16 - 1.0f ? least : 0.0f;
}
kernel void fsr3_change(constant Up &c [[buffer(0)]], device const float4 &light [[buffer(2)]], texture2d<float> luma [[texture(0)]], texture2d<float> luma_was [[texture(1)]], texture2d<float> mv [[texture(2)]],
    texture2d<float, access::write> m0 [[texture(3)]], texture2d<float, access::write> m1 [[texture(4)]], texture2d<float, access::write> m2 [[texture(5)]],
    threadgroup float2 *t [[threadgroup(0)]], uint2 group [[threadgroup_position_in_grid]], uint2 l [[thread_position_in_threadgroup]]) {
    uint2 g = held(int2(group * 8 + l), c.in);
    float2 uv = (float2(g) + 0.5f) / c.in;
    float d = 0.0f;
    if (!(c.flags & FRESH)) {
        float2 was = uv + c.jitter_was / c.in_was + mv.read(g).xy;
        if (inside(was)) {
            Five a, b;
            int2 p = int2(floor((uv + c.jitter / c.in) * c.in)), q = int2(floor(was * c.in_was));
            for (int i = 0; i < 5; i++) {
                a.v[i] = max(luma.read(held(p + AT5[i], c.in)).x * light.x, TINY);
                b.v[i] = max(luma_was.read(held(q + AT5[i], c.in_was)).x * c.pre * light.x, TINY);
            }
            d = differ(a, b);
        }
    }
    t[l.y * 8 + l.x] = float2(d, sign(d));
    for (uint s = 1; s <= 4; s *= 2) {
        threadgroup_barrier(mem_flags::mem_threadgroup);
        if (any((l & (s * 2 - 1)) != 0)) continue;
        uint k = l.y * 8 + l.x;
        float2 v = 0.25f * (t[k] + t[k + s] + t[k + s * 8] + t[k + s * 9]);
        t[k] = v;
        uint2 to = (group * 8 + l) / (s * 2);
        if (s == 1) m0.write(float4(v, 0, 0), to); else if (s == 2) m1.write(float4(v, 0, 0), to); else m2.write(float4(v, 0, 0), to);
    }
}
kernel void fsr3_changed(constant Up &c [[buffer(0)]], texture2d<float> m0 [[texture(0)]], texture2d<float> m1 [[texture(1)]], texture2d<float> m2 [[texture(2)]], texture2d<float, access::write> out [[texture(3)]], uint2 g [[thread_position_in_grid]]) {
    float2 size = half_in(c);
    if (any(float2(g) >= size)) return;
    float2 uv = held_uv((float2(g) + 0.5f) / size + c.jitter / c.in, size, c.room * 0.5f);
    float2 a = m0.sample(ls, uv).xy, b = m1.sample(ls, uv).xy, d = m2.sample(ls, uv).xy;
    out.write(saturate(max(abs(a.x * a.y), max(abs(b.x * b.y), abs(d.x * d.y)))), g);
}

// 4. How far the past can be trusted for each rendered pixel: x reactive, y just uncovered, z changed light, w frames gathered.
kernel void fsr3_trust(constant Up &c [[buffer(0)]], device const uint *was [[buffer(1)]], device const float4 &light [[buffer(2)]],
    texture2d<float> mv_in [[texture(0)]], texture2d<float> near_in [[texture(1)]], texture2d<float> reactive [[texture(2)]], texture2d<float> changed [[texture(3)]],
    texture2d<float> kept_was [[texture(4)]], texture2d<float, access::write> kept [[texture(5)]], texture2d<float> luma [[texture(6)]],
    texture2d<float, access::write> out [[texture(7)]], texture2d<float, access::write> locks [[texture(8)]], uint2 g [[thread_position_in_grid]]) {
    if (any(float2(g) >= c.in)) return;
    float2 uv = (float2(g) + 0.5f) / c.in, mv = mv_in.read(g).xy;
    float depth = near_in.read(g).x, z = away(c, depth), fast = speed(mv);
    // just uncovered: what stood there in the last frame was clearly nearer
    float free = 0.0f;
    if (!(c.flags & FRESH)) {
        Four f = four(uv + (fast > mix(0.25f, 0.75f, saturate(min(z, HUGE16) / 100.0f)) ? mv : float2(0.0f)), c.in);
        float w = 0.0f, near_width = length(c.in * 0.5f) * 1.37e-05f;
        bool maybe = true;
        for (int i = 0; i < 4 && maybe; i++) {
            if (f.w[i] <= TINY * 10.0f) continue;
            uint2 p = held(f.base + AT4[i], c.in);
            float z_was = away(c, as_type<float>(was[p.y * uint(c.in.x) + p.x])), d = z - z_was;
            maybe = d > 1.175494351e-38f;
            if (maybe) { free += saturate(near_width * max(z, z_was) / d) * f.w[i]; w += f.w[i]; }
        }
        free = maybe && w > 0.0f ? saturate(1.0f - free / w) : 0.0f;
    }
    // light that changed, or what the title marks
    float change = saturate(changed.sample(ls, held_uv(uv - c.jitter / c.in, half_in(c), c.room * 0.5f)).x);
    if (c.flags & REACTIVE) for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) change = max(change, saturate(reactive.read(held(int2(g) + int2(x, y), c.in)).x));
    // motion that comes apart
    float apart = 0.0f;
    int2 q = int2((uv + mv) * c.in);
    if (fast > 0.0f && on(q, c.in))
        apart = (1.0f - saturate(speed(mv_in.read(uint2(q)).xy) / fast)) * ratio(away(c, near_in.read(uint2(q)).x), z) * saturate(fast / 10.0f);
    // frames gathered, a third of the way each
    float n = 0.0f;
    float2 then = uv + mv;
    if (!(c.flags & FRESH) && inside(then)) n = saturate(kept_was.sample(ls, held_uv(then, c.in_was, c.room)).x);
    n = mix(n, 0.0f, change);
    n = mix(n, min(-1.0f / 3.0f, n), free);
    n *= round(n * 100.0f) > 1.0f;
    kept.write(saturate(n + 1.0f / 3.0f), g);
    out.write(float4(saturate(apart), free, change, n), g);
    // a thing thinner than a pixel is held on to
    const int2 o[9] = { int2(0,0), int2(-1,-1), int2(0,-1), int2(1,-1), int2(-1,0), int2(1,0), int2(-1,1), int2(0,1), int2(1,1) };
    float v[9], lo = 3e38f, hi = 0.0f;
    for (int i = 0; i < 9; i++) { v[i] = luma.read(held(int2(g) + o[i], c.in)).x * light.x; lo = min(lo, v[i]); hi = max(hi, v[i]); }
    if (!(hi - lo > 1e-9f)) return;
    float other_lo = 3e38f, other_hi = 0.0f;
    uint like = 1;
    for (int i = 1; i < 9; i++) {
        if (abs(v[i] - v[0]) / (hi - lo) < 0.9f) like |= 1u << i;
        else { other_lo = min(other_lo, v[i]); other_hi = max(other_hi, v[i]); }
    }
    if (!(v[0] > other_hi || v[0] < other_lo)) return;
    const uint square[4] = { 0x17, 0x2D, 0xD1, 0x1A1 }; // 0,1,2,4  0,2,3,5  0,4,6,7  0,5,7,8
    for (int i = 0; i < 4; i++) if ((like & square[i]) == square[i]) return;
    float lock = 1.0f - lo / hi;
    int2 to = int2(floor((float2(g) + 0.5f - c.jitter) / c.in * c.out));
    if (lock > 0.01f && on(to, c.out)) locks.write(lock, uint2(to));
}

// 5. Does the brightness go up and down with the jitter? Then it is held rather than followed.
kernel void fsr3_steady(constant Up &c [[buffer(0)]], device const float4 &light [[buffer(2)]], texture2d<float> mv_in [[texture(0)]], texture2d<float> trust [[texture(1)]], texture2d<float> luma [[texture(2)]],
    texture2d<float> past_was [[texture(3)]], texture2d<float, access::write> past [[texture(4)]], texture2d<float, access::write> out [[texture(5)]], uint2 g [[thread_position_in_grid]]) {
    if (any(float2(g) >= c.in)) return;
    float2 mv = mv_in.read(g).xy, uv = (float2(g) + 0.5f) / c.in, now = held_uv(uv + c.jitter / c.in, c.in, c.room), then = uv + c.jitter_was / c.in_was + mv;
    float4 h = 0.0f;
    float restless = 0.0f;
    if (!(c.flags & FRESH) && inside(then)) {
        float4 t = trust.sample(ls, now);
        if (t.w > 0.9f) {
            float v = luma.sample(ls, now).x * light.x;
            h = past_was.sample(ls, held_uv(then, c.in_was, c.room)) * c.pre * light.x;
            float d0 = v - h.x, s0 = ratio(v, h.x, 1.0f), best = s0;
            if (s0 < 1.0f) {
                for (int i = 1; i < 4; i++) if (sign(d0) == sign(v - h[i])) best = max(best, ratio(v, h[i]));
                restless = best > s0;
            }
            h = float4(v, h.xyz) / light.x;
            restless *= h.w != 0.0f;
            restless *= (1.0f - saturate(speed(mv) / 20.0f)) * (1.0f - t.y) * (1.0f - t.x) * (1.0f - t.z);
        }
    }
    past.write(fmin(h, HUGE16), g);
    out.write(restless, g);
}

// 6. The full-size picture: this frame's nearest pixels added to the last picture, which moved along and is held in their range.
static float lobe2(float x2) { x2 = min(x2, 4.0f); float a = 0.4f * x2 - 1.0f, b = 0.25f * x2 - 1.0f; return (1.5625f * a * a - 0.5625f) * (b * b); }
static float4 lobes(float f) { float4 d = float4(-1.0f, 0.0f, 1.0f, 2.0f) - f, w = float4(lobe2(d.x*d.x), lobe2(d.y*d.y), lobe2(d.z*d.z), lobe2(d.w*d.w)); return w / (w.x + w.y + w.z + w.w); }
static float4 past_at(texture2d<float> t, float2 uv, float2 size) {
    float2 p = uv * size - 0.5f, f = fract(p);
    int2 b = int2(floor(p));
    float4 wx = lobes(f.x), wy = lobes(f.y), s = 0.0f, lo = HUGE16, hi = 0.0f;
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) {
        float4 v = t.read(uint2(clamp(b + int2(x, y) - 1, int2(0), int2(size) - 1)));
        s += v * (wx[x] * wy[y]);
        if ((x == 1 || x == 2) && (y == 1 || y == 2)) { lo = min(lo, v); hi = max(hi, v); }
    }
    return clamp(s, lo, hi);
}
kernel void fsr3_gather(constant Up &c [[buffer(0)]], device const float4 &light [[buffer(2)]], texture2d<float> color [[texture(0)]], texture2d<float> mv_in [[texture(1)]], texture2d<float> trust [[texture(2)]],
    texture2d<float> restless [[texture(3)]], texture2d<float> far [[texture(4)]], texture2d<float> was [[texture(5)]], texture2d<float, access::read_write> locks [[texture(6)]], texture2d<float, access::write> out [[texture(7)]],
    uint2 g [[thread_position_in_grid]]) {
    if (any(float2(g) >= c.out)) return;
    const float e = light.x;
    float2 uv = (float2(g) + 0.5f) / c.out, luv = uv + c.jitter / c.in, mv = mv_in.read(held(int2(uv * c.in), c.in)).xy, then = uv + mv;
    float fast = speed(mv);
    float held_on = restless.sample(ls, held_uv(uv, c.in, c.room)).x;
    float metres = far.sample(ls, held_uv(luv, half_in(c), c.room * 0.5f)).x;
    float4 t = saturate(trust.sample(ls, held_uv(luv, c.in, c.room)));
    t.w *= round(t.w * 100.0f) > 1.0f;
    const bool fresh = !inside(then) || (c.flags & FRESH);
    float3 past = 0.0f;
    float lock = 0.0f, lock_now = 0.0f;
    if (!fresh) { float4 h = past_at(was, then, c.out_was); past = ycc(tone(clean(h.rgb) * c.pre * e)); lock = clamp(h.a, 0.0f, 2.0f); }
    // the hold on thin things
    float wears = max(t.z, max(t.x, t.y));
    lock = max(0.0f, lock - wears * 2.0f);
    lock_now = saturate(saturate(lock - 1.0f));
    lock = clamp(lock + locks.read(g).x * (1.0f - t.x), 0.0f, 2.0f);
    lock = max(0.0f, lock - 0.1f / c.phases * (1.0f - wears));
    lock *= inside(uv - mv);
    float weight = min(t.w, mix(t.w, 0.15f, saturate(fast / 0.5f)));
    // this frame's 3x3 pixels around the place
    float2 at = (float2(g) + 0.5f) * c.in / c.out;
    int2 px = int2(floor(at));
    float2 there = float2(px) + 0.5f - c.jitter, off = there - at;
    bool2 flip = there > at;
    int2 tl = select(int2(-1), int2(-2), flip);
    const bool first = t.w == 0.0f;
    float wide = min(1.99f, c.out.x / c.in.x), slim = max(1.0f, (1.0f + wide) * 0.3f);
    float k = mix(slim, wide, min(1.0f - t.y * 0.5f, min(1.0f - t.z, saturate(weight * 5.0f))));
    float3 sum = 0.0f, lo = 3e38f, hi = -3e38f, mid = 0.0f, dev = 0.0f;
    float sw = 0.0f, bw = 0.0f;
    for (int y = 0; y < 3; y++) for (int x = 0; x < 3; x++) {
        int2 cr = int2(flip.x ? 3 - x : x, flip.y ? 3 - y : y) + tl;
        float3 v = clean(color.read(held(px + cr, c.in)).rgb) * e;
        v = ycc(tone(v));
        float2 d = off + float2(cr);
        float here = on(px + cr, c.in), d2 = dot(d, d), w = here * lobe2(d2 * k * k), b = here * exp(-2.3f * d2);
        sum += v * w; sw += w;
        lo = min(lo, v); hi = max(hi, v); mid += v * b; dev += v * v * b; bw += b;
    }
    bw = abs(bw) > 1.175494351e-38f ? bw : 1.0f;
    mid /= bw; dev = sqrt(abs(dev / bw - mid * mid));
    if (first) { sum = mid; sw = 1.0f; weight = 0.0f; }
    else if (sw > TINY) { sum = clamp(sum / sw, lo, hi); sw *= 0.74f / 16.0f; }
    else sw = 0.0f;
    // the past in the range of what is here now
    float tight = max(max(saturate(fast / 20.0f), saturate(0.75f - metres / 20.0f)), max(1.0f - t.w, max(sqrt(t.x), t.z)));
    float3 box = dev * float3(1.7f, 1.0f, 1.0f) * mix(3.0f, 1.0f, tight), n = (past - mid) / max(box, 1.193e-7f);
    if (length(n) > 1.0f) past = mix(normalize(n) * box + mid, past, saturate(max(held_on, lock_now) * t.w * (1.0f - t.y)));
    weight = max(TINY, weight * (weight > TINY) + sw);
    float3 r = mix(past, sum, saturate(sw / weight));
    r = untone(rgb(r)) / e;
    out.write(float4(clean(r), lock), g);
    locks.write(0.0f, g);
}

// ---- from this frame alone. The title moves its picture by a part of a pixel in every frame, so that is taken back here.
static float3 seen(texture2d<float> t, int2 p, constant Up &c) { return sqrt(tone(clean(t.read(held(p, c.in)).rgb))); }
static void easu_set(thread float2 &dir, thread float &len, float w, float a, float b, float m, float d, float e) {
    float dc = d - m, cb = m - b, x = max(abs(dc), abs(cb)), dx = d - b, ec = e - m, ca = m - a, y = max(abs(ec), abs(ca)), dy = e - a;
    float lx = x > 0.0f ? saturate(abs(dx) / x) : 0.0f, ly = y > 0.0f ? saturate(abs(dy) / y) : 0.0f;
    dir += float2(dx, dy) * w; len += (lx * lx + ly * ly) * w;
}
static float3 easu(texture2d<float> t, float2 at, constant Up &c) {
    float2 p = at - 0.5f, f = fract(p);
    int2 b0 = int2(floor(p));
    //      b c        the letters of AMD's drawing; f is the pixel at or before the place
    //    e f g h
    //    i j k l
    //      n o
    const int2 o[12] = { int2(0,-1), int2(1,-1), int2(-1,0), int2(0,0), int2(1,0), int2(2,0), int2(-1,1), int2(0,1), int2(1,1), int2(2,1), int2(0,2), int2(1,2) };
    float3 v[12]; float l[12];
    for (int i = 0; i < 12; i++) { v[i] = seen(t, b0 + o[i], c); l[i] = 0.5f * v[i].r + v[i].g + 0.5f * v[i].b; }
    float2 dir = 0.0f; float len = 0.0f;
    easu_set(dir, len, (1-f.x)*(1-f.y), l[0], l[2], l[3], l[4], l[7]);
    easu_set(dir, len, f.x*(1-f.y), l[1], l[3], l[4], l[5], l[8]);
    easu_set(dir, len, (1-f.x)*f.y, l[3], l[6], l[7], l[8], l[10]);
    easu_set(dir, len, f.x*f.y, l[4], l[7], l[8], l[9], l[11]);
    float r = dot(dir, dir);
    dir = r < 1.0f / 32768.0f ? float2(1.0f, 0.0f) : dir * rsqrt(r);
    len *= 0.5f; len *= len;
    float stretch = 1.0f / max(abs(dir.x), abs(dir.y));
    float2 len2 = float2(1.0f + (stretch - 1.0f) * len, 1.0f - 0.5f * len);
    float lob = 0.5f + (0.21f - 0.5f) * len, clp = 1.0f / lob, w = 0.0f;
    float3 sum = 0.0f;
    for (int i = 0; i < 12; i++) {
        float2 d = float2(o[i]) - f, q = float2(dot(d, dir), dot(d, float2(-dir.y, dir.x))) * len2;
        float d2 = min(dot(q, q), clp), a = 0.4f * d2 - 1.0f, b = lob * d2 - 1.0f, k = (1.5625f * a * a - 0.5625f) * b * b;
        sum += v[i] * k; w += k;
    }
    return clamp(sum / w, min(min(v[3], v[4]), min(v[7], v[8])), max(max(v[3], v[4]), max(v[7], v[8])));
}
static float3 cubic(texture2d<float> t, float2 at, constant Up &c) {
    float2 p = at - 0.5f, f = fract(p);
    int2 b = int2(floor(p));
    float2 w[4] = { f*(-0.5f + f*(1.0f - 0.5f*f)), 1.0f + f*f*(-2.5f + 1.5f*f), f*(0.5f + f*(2.0f - 1.5f*f)), f*f*(-0.5f + 0.5f*f) };
    float3 s = 0.0f, lo = 9.0f, hi = 0.0f;
    for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) {
        float3 v = seen(t, b + int2(x, y) - 1, c);
        s += v * (w[x].x * w[y].y);
        if ((x == 1 || x == 2) && (y == 1 || y == 2)) { lo = min(lo, v); hi = max(hi, v); }
    }
    return clamp(s, lo, hi);
}
static void put(texture2d<float, access::write> dst, texture2d<uint, access::write> dst9, constant Up &c, float3 v, uint2 g) {
    if (c.flags & PACKS) dst9.write(uint4(pack9(v), 0, 0, 0), g); else dst.write(float4(clean(v), 1.0f), g);
}
kernel void up_spatial(constant Up &c [[buffer(0)]], texture2d<float> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]], texture2d<uint, access::write> dst9 [[texture(2)]], uint2 g [[thread_position_in_grid]]) {
    if (any(float2(g) >= c.out)) return;
    float2 at = (float2(g) + 0.5f) * c.in / c.out + c.jitter;
    float3 v;
    if (c.method == 2) v = easu(src, at, c);
    else if (c.method == 3) v = cubic(src, at, c);
    else {
        Four f = four(at / c.in, c.in);
        v = 0.0f;
        for (int i = 0; i < 4; i++) v += seen(src, f.base + AT4[i], c) * f.w[i];
    }
    put(dst, dst9, c, untone(v * v), g);
}

// The last step: RCAS or CAS, or as it is, into the title's own texture.
static float3 toned(texture2d<float> t, int2 p, constant Up &c) { return tone(clean(t.read(held(p, c.out)).rgb)); }
kernel void up_finish(constant Up &c [[buffer(0)]], texture2d<float> src [[texture(0)]], texture2d<float, access::write> dst [[texture(1)]], texture2d<uint, access::write> dst9 [[texture(2)]], uint2 g [[thread_position_in_grid]]) {
    if (any(float2(g) >= c.out)) return;
    int2 p = int2(g);
    if (!(c.flags & CAS) && c.sharp <= 0.001f) { put(dst, dst9, c, clean(src.read(g).rgb), g); return; }
    float3 b = toned(src, p + int2(0,-1), c), d = toned(src, p + int2(-1,0), c), e = toned(src, p, c), f = toned(src, p + int2(1,0), c), h = toned(src, p + int2(0,1), c), v;
    if (c.flags & CAS) {
        float3 a = toned(src, p + int2(-1,-1), c), q = toned(src, p + int2(1,-1), c), r = toned(src, p + int2(-1,1), c), i = toned(src, p + int2(1,1), c);
        float3 mn = min(min(min(d, e), min(f, b)), h), mx = max(max(max(d, e), max(f, b)), h);
        mn += min(min(mn, min(a, q)), min(r, i)); mx += max(max(mx, max(a, q)), max(r, i));
        float w = sqrt(saturate(min(mn, 2.0f - mx) / max(mx, 1e-6f))).g * (-1.0f / mix(8.0f, 5.0f, saturate(c.sharp)));
        v = saturate(((b + d + f + h) * w + e) / (1.0f + 4.0f * w));
    } else {
        float3 mn = min(min(b, d), min(f, h)), mx = max(max(b, d), max(f, h));
        float3 lobe3 = max(-mn / max(4.0f * mx, 1e-6f), (1.0f - mx) / min(4.0f * mn - 4.0f, -1e-6f));
        float lobe = clamp(max(lobe3.r, max(lobe3.g, lobe3.b)), -0.1875f, 0.0f) * exp2(2.0f * saturate(c.sharp) - 2.0f);
        const float3 k(0.5f, 1.0f, 0.5f);
        float bl = dot(b, k), dl = dot(d, k), el = dot(e, k), fl = dot(f, k), hl = dot(h, k);
        float span = max(max(max(bl, dl), max(el, fl)), hl) - min(min(min(bl, dl), min(el, fl)), hl);
        lobe *= 1.0f - 0.5f * saturate(abs(0.25f * (bl + dl + fl + hl) - el) / max(span, 1e-6f)); // less on noise
        v = saturate(((b + d + f + h) * lobe + e) / (4.0f * lobe + 1.0f));
    }
    put(dst, dst9, c, untone(v), g);
}
)METAL";

struct up_args {
    vector_float2 in, in_was, out, out_was, room, jitter, jitter_was, mv, mv_cancel, view;
    float phases, dt, pre, frame, sharp; uint32_t flags, method, pad;
};
enum { UP_REVERSED = 1, UP_WIDE_MV = 2, UP_AUTO = 4, UP_REACTIVE = 8, UP_FRESH = 16, UP_EXPOSED = 32, UP_DEPTH = 64, UP_PACKS = 128, UP_CAS = 256, UP_MARKS = 512 };
enum { UP_CLEAR, UP_CLEAR_LOCKS, UP_INPUTS, UP_HALF, UP_TILES, UP_LIGHT, UP_CHANGE, UP_CHANGED, UP_TRUST, UP_STEADY, UP_GATHER, UP_SPATIAL, UP_FINISH, UP_DETAIL, UP_KERNELS };

static _Atomic int up_state; // 0 not asked for, 1 being made, 2 ready, 3 failed
static id<MTLComputePipelineState> up_pso[UP_KERNELS];

// Compiled away from the frame, the first time anything here is asked for; until then MetalFX goes on.
static BOOL up_ready(void)
{
    int none = 0;
    if (atomic_compare_exchange_strong(&up_state, &none, 1))
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            static NSString *const names[UP_KERNELS] = { @"fsr3_clear", @"fsr3_clear_locks", @"fsr3_inputs", @"fsr3_half", @"fsr3_tiles", @"fsr3_light", @"fsr3_change",
                                                         @"fsr3_changed", @"fsr3_trust", @"fsr3_steady", @"fsr3_gather", @"up_spatial", @"up_finish", @"up_detail" };
            NSError *e = nil;
            id<MTLLibrary> lib = [device newLibraryWithSource:[UP_SOURCE stringByAppendingString:DETAIL_SOURCE] options:nil error:&e];
            BOOL all = lib != nil;
            for (int i = 0; i < UP_KERNELS && all; i++) {
                id<MTLFunction> f = [lib newFunctionWithName:names[i]];
                up_pso[i] = f ? [device newComputePipelineStateWithFunction:f error:&e] : nil;
                all = up_pso[i] != nil;
            }
            if (!all) fprintf(stderr, "silvex_metal: SILVEX_UPSCALER: MetalFX stays, the others cannot be made: %s\n", e.localizedDescription.UTF8String ?: "?");
            atomic_store(&up_state, all ? 2 : 3);
        });
    return atomic_load(&up_state) == 2;
}

// What the title gives for one real frame: everything it already hands to its upscaler, nothing more.
struct up_frame {
    __unsafe_unretained id<MTLTexture> color, depth, motion, exposure, reactive, dst;
    uint32_t in_w, in_h, out_w, out_h;
    float jx, jy, mvx, mvy, pre, sharp, near, far, dt;
    u64 flags;      // the title's own: 0x2 full-size motion, 0x4 with jitter, 0x8 reversed depth, 0x10 no far plane, 0x20 own exposure
    BOOL reset;
};
struct up_pass { int k; __unsafe_unretained id<MTLTexture> tex[9]; MTLSize groups, threads; };
struct up_plan { int n; struct up_pass pass[14]; struct up_args a; __unsafe_unretained id<MTLBuffer> was, tiles, light; };

static struct up_pass *up_add(struct up_plan *p, int k, float w, float h)
{
    struct up_pass *s = &p->pass[p->n++];
    memset(s, 0, sizeof *s);
    s->k = k; s->threads = MTLSizeMake(8, 8, 1);
    s->groups = MTLSizeMake(((NSUInteger)w + 7) / 8, ((NSUInteger)h + 7) / 8, 1);
    return s;
}

static __strong id<MTLTexture> up_tex[24];
static __strong id<MTLBuffer> up_buf[3];
static id<MTLTexture> up_texture(int i, MTLPixelFormat f, NSUInteger w, NSUInteger h, NSMutableArray *retain)
{
    static u64 tw[24], th[24], tf[24], tu[24];
    if (!mfx_ensure_private_tex(&up_tex[i], &tw[i], &th[i], &tf[i], &tu[i], w, h, f, MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite, retain)) return nil;
    return up_tex[i];
}
static id<MTLBuffer> up_buffer(int i, NSUInteger bytes, NSMutableArray *retain)
{
    if (up_buf[i].length < bytes) {
        if (up_buf[i]) { [retain addObject:up_buf[i]]; defer_unresident(up_buf[i]); }
        up_buf[i] = [device newBufferWithLength:bytes options:MTLResourceStorageModePrivate | MTLResourceHazardTrackingModeUntracked];
        if (up_buf[i]) make_resident(up_buf[i]);
    }
    return up_buf[i];
}

// FSR 3's pictures take about 45 MB at 1080p: they go when it is not in use.
static void up_let_go(NSMutableArray *retain)
{
    if (!up_tex[0]) return;
    for (int i = 0; i < 24; i++) if (up_tex[i]) { [retain addObject:up_tex[i]]; defer_unresident(up_tex[i]); up_tex[i] = nil; }
    for (int i = 0; i < 3; i++) if (up_buf[i]) { [retain addObject:up_buf[i]]; defer_unresident(up_buf[i]); up_buf[i] = nil; }
}

// Says in the log which way is in use, each time it changes.
static void up_say(int method, BOOL cas, const struct up_frame *f)
{
    static int said = -1;
    int now = method * 2 + (cas ? 1 : 0);
    if (now == said || (said < 0 && !now)) return;
    said = now;
    static const char *names[] = { "MetalFX", "FSR 3.1", "FSR 1", "bicubic", "bilinear" };
    fprintf(stderr, "silvex_metal: upscaler: %s%s, %ux%u to %ux%u; made frames: the engine's own\n", names[method], cas ? " with CAS" : "", f->in_w, f->in_h, f->out_w, f->out_h);
}

static BOOL up_fsr3_wants(const struct up_frame *f)
{
    return f->depth && f->motion && (f->depth.usage & MTLTextureUsageShaderRead) && (f->motion.usage & MTLTextureUsageShaderRead)
        && f->in_w >= 64 && f->in_h >= 64 && f->in_w <= f->out_w && f->in_h <= f->out_h
        && f->in_w <= f->color.width && f->in_h <= f->color.height && f->in_w <= f->depth.width && f->in_h <= f->depth.height;
}

// A kernel names every texture it may read, and each needs one bound even where a flag leaves it out: a plain or a depth
// format, a float or a packed picture, no reactive mask, no exposure. One pixel each, never read or written.
static BOOL up_fill(struct up_plan *p)
{
    static __strong id<MTLTexture> none[3];
    static const MTLPixelFormat formats[3] = { MTLPixelFormatRGBA8Unorm, MTLPixelFormatR32Uint, MTLPixelFormatDepth32Float };
    for (int i = 0; i < 3; i++) if (!none[i]) {
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:formats[i] width:1 height:1 mipmapped:NO];
        d.storageMode = MTLStorageModePrivate;
        d.usage = MTLTextureUsageShaderRead | (i < 2 ? MTLTextureUsageShaderWrite : 0);
        if (!(none[i] = [device newTextureWithDescriptor:d])) return NO;
        make_resident(none[i]);
    }
    for (int i = 0; i < p->n; i++) {
        struct up_pass *s = &p->pass[i];
        int from = -1, to = -1;
        if (s->k == UP_INPUTS || s->k == UP_SPATIAL || s->k == UP_FINISH || s->k == UP_DETAIL) from = 1, to = 2;
        else if (s->k == UP_TRUST) from = to = 2;
        else if (s->k == UP_LIGHT) from = to = 0;
        if (s->k == UP_DETAIL && !s->tex[3]) s->tex[3] = none[0];
        for (int k = from; k >= 0 && k <= to; k++)
            if (!s->tex[k]) s->tex[k] = none[k != 2 || s->k == UP_TRUST ? 0 : s->k == UP_INPUTS ? 2 : 1];
    }
    return YES;
}

// The last step alone, over a picture that is already full-size (MetalFX's): CAS, or silvex-detail.h.
static void up_finish_add(struct up_plan *p, int k, id<MTLTexture> from, id<MTLTexture> dst)
{
    struct up_pass *s = up_add(p, k, p->a.out.x, p->a.out.y);
    s->tex[0] = from; s->tex[p->a.flags & UP_PACKS ? 2 : 1] = dst;
}
static BOOL up_after_plan(struct up_plan *p, BOOL cas, id<MTLTexture> from, id<MTLTexture> dst, id<MTLTexture> marks, uint32_t w, uint32_t h, float sharp)
{
    if (!up_ready()) return NO;
    memset(p, 0, sizeof *p);
    p->a.out = (vector_float2){ w, h }; p->a.sharp = cas ? sharp : up_detail_amount(sharp);
    p->a.flags = (cas ? UP_CAS : 0) | (dst.pixelFormat == MTLPixelFormatR32Uint ? UP_PACKS : 0);
    up_finish_add(p, cas ? UP_FINISH : UP_DETAIL, from, dst);
    if (!cas && marks) { p->a.flags |= UP_MARKS; p->pass[0].tex[3] = marks; }
    return up_fill(p);
}

// HAND-OFF 1. The passes that turn `f` into the title's full-size texture with `method`, in their order; every one reads what the
// one before wrote. NO: not possible, and MetalFX makes the picture as before. `between`: a full-size texture to sharpen from.
// One upscale a frame, as the title does it. The history starts anew by itself after a frame without this method, a new size,
// or the title's own word for a cut.
static BOOL up_plan_make(struct up_plan *p, const struct up_frame *f, int method, BOOL cas, id<MTLTexture> between, BOOL first, NSMutableArray *retain)
{
    if (method <= UP_METALFX || method > UP_BILINEAR || !up_ready() || !(f->color.usage & MTLTextureUsageShaderRead)) return NO;
    if (method == UP_FSR3 && !up_fsr3_wants(f)) return NO;
    memset(p, 0, sizeof *p);
    static struct { vector_float2 in, out, jitter, room; float pre, phases, frame; int now; } was;
    struct up_args *a = &p->a;
    a->in = (vector_float2){ f->in_w, f->in_h }; a->out = (vector_float2){ f->out_w, f->out_h };
    a->jitter = (vector_float2){ isfinite(f->jx) ? f->jx : 0, isfinite(f->jy) ? f->jy : 0 };
    a->sharp = f->sharp; a->method = (uint32_t)method;
    a->flags = (f->dst.pixelFormat == MTLPixelFormatR32Uint ? UP_PACKS : 0) | (cas ? UP_CAS : 0);
    if (method != UP_FSR3) {
        BOOL sharpens = cas || (method == UP_FSR1 && f->sharp > 0.001f);
        if (sharpens && !between) return NO;
        struct up_pass *s = up_add(p, UP_SPATIAL, f->out_w, f->out_h);
        s->tex[0] = f->color;
        s->tex[!sharpens && (a->flags & UP_PACKS) ? 2 : 1] = sharpens ? between : f->dst;
        if (sharpens) up_finish_add(p, UP_FINISH, between, f->dst);
        return up_fill(p);
    }

    // The textures only grow with the title's dynamic resolution, in steps of 64, so that a new size does not make new ones each time.
    vector_float2 room = { (float)((f->in_w + 63) / 64 * 64), (float)((f->in_h + 63) / 64 * 64) };
    BOOL same_out = was.out.x == a->out.x && was.out.y == a->out.y;
    if (same_out) { room.x = fmaxf(room.x, was.room.x); room.y = fmaxf(room.y, was.room.y); }
    BOOL fresh = first || f->reset || !same_out || room.x != was.room.x || room.y != was.room.y;
    const NSUInteger w = (NSUInteger)room.x, h = (NSUInteger)room.y;
    enum { MV, NEAR, FAR, FAR2, M0, M1, M2, CHANGED, TRUST, RESTLESS, LOCKS, LUMA, LUMA2, KEPT, KEPT2, PAST, PAST2, FULL, FULL2, ALL };
    const struct { MTLPixelFormat f; NSUInteger w, h; } want[ALL] = {
        { MTLPixelFormatRG16Float, w, h }, { MTLPixelFormatR32Float, w, h }, { MTLPixelFormatR16Float, w, h }, { MTLPixelFormatR16Float, w / 2, h / 2 },
        { MTLPixelFormatRG16Float, w / 2, h / 2 }, { MTLPixelFormatRG16Float, w / 4, h / 4 }, { MTLPixelFormatRG16Float, w / 8, h / 8 }, { MTLPixelFormatR8Unorm, w / 2, h / 2 },
        { MTLPixelFormatRGBA8Unorm, w, h }, { MTLPixelFormatR8Unorm, w, h }, { MTLPixelFormatR8Unorm, f->out_w, f->out_h },
        { MTLPixelFormatR16Float, w, h }, { MTLPixelFormatR16Float, w, h }, { MTLPixelFormatR8Unorm, w, h }, { MTLPixelFormatR8Unorm, w, h },
        { MTLPixelFormatRGBA16Float, w, h }, { MTLPixelFormatRGBA16Float, w, h },
        { MTLPixelFormatRGBA16Float, f->out_w, f->out_h }, { MTLPixelFormatRGBA16Float, f->out_w, f->out_h },
    };
    __unsafe_unretained id<MTLTexture> t[ALL];
    for (int i = 0; i < ALL; i++) {
        __unsafe_unretained id<MTLTexture> old = up_tex[i];
        t[i] = up_texture(i, want[i].f, want[i].w, want[i].h, retain);
        if (!t[i]) { was.out.x = 0; return NO; }
        if (t[i] != old) fresh = YES;
    }
    p->was = up_buffer(0, w * h * 4, retain);
    p->tiles = up_buffer(1, (w / 32 + 1) * (h / 32 + 1) * 8, retain);
    p->light = up_buffer(2, 256, retain);
    if (!p->was || !p->tiles || !p->light) { was.out.x = 0; return NO; }

    const float pre = isfinite(f->pre) && f->pre > 0 ? f->pre : 1;
    a->room = room;
    a->in_was = fresh ? a->in : was.in; a->out_was = a->out;
    a->jitter_was = fresh ? a->jitter : was.jitter;
    a->pre = fresh ? 1 : pre / was.pre;
    vector_float2 mv_size = f->flags & 0x2 ? a->out : a->in;
    a->mv = (vector_float2){ (isfinite(f->mvx) ? f->mvx : 1), (isfinite(f->mvy) ? f->mvy : 1) } / mv_size;
    if (f->flags & 0x4) a->mv_cancel = (a->jitter_was - a->jitter) / mv_size;
    a->dt = f->dt > 0 && f->dt < 1 ? f->dt : 1.0f / 30.0f;
    // How long a jitter round is, one step nearer in a frame, as the title changes its size
    float phases = floorf(8 * (a->out.x / a->in.x) * (a->out.x / a->in.x));
    a->phases = fresh ? phases : was.phases + (phases > was.phases ? 1 : phases < was.phases ? -1 : 0);
    a->frame = fresh ? 0 : was.frame + 1;
    const BOOL rev = (f->flags & 0x8) != 0, endless = (f->flags & 0x10) != 0;
    float lo = fminf(f->near, f->far), hi = fmaxf(f->near, f->far);
    if (!(lo > 0) || !isfinite(hi) || hi <= lo) { lo = 0.1f; hi = 10000; }
    if (rev) { float x = lo; lo = hi; hi = x; }
    const float q = hi / (lo - hi);
    a->view = (vector_float2){ endless ? (rev ? -FLT_EPSILON : 1 + FLT_EPSILON) : -q, endless ? (rev ? hi : -lo - FLT_EPSILON) : q * lo };
    const BOOL given = f->exposure && !(f->flags & 0x20) && (f->exposure.usage & MTLTextureUsageShaderRead);
    const BOOL marks = f->reactive && f->reactive.width >= f->in_w && f->reactive.height >= f->in_h && (f->reactive.usage & MTLTextureUsageShaderRead);
    const MTLPixelFormat df = f->depth.pixelFormat;
    const BOOL plain = df == MTLPixelFormatR32Float || df == MTLPixelFormatR16Float || df == MTLPixelFormatR16Unorm;
    a->flags |= (rev ? UP_REVERSED : 0) | (f->flags & 0x2 ? UP_WIDE_MV : 0) | (f->flags & 0x20 ? UP_AUTO : given ? UP_EXPOSED : 0) | (marks ? UP_REACTIVE : 0) | (fresh ? UP_FRESH : 0) | (plain ? 0 : UP_DEPTH);

    const int now = was.now ^ 1, last = was.now;
    struct up_pass *s = up_add(p, UP_CLEAR, 0, 0);
    s->threads = MTLSizeMake(64, 1, 1); s->groups = MTLSizeMake(((NSUInteger)f->in_w * f->in_h + 63) / 64, 1, 1);
    if (fresh) { s = up_add(p, UP_CLEAR_LOCKS, f->out_w, f->out_h); s->tex[0] = t[LOCKS]; }
#define UP_PASS(kernel, x, y, ...) do { s = up_add(p, kernel, x, y); __unsafe_unretained id<MTLTexture> l_[] = { __VA_ARGS__ }; memcpy(s->tex, l_, sizeof l_); } while (0)
    UP_PASS(UP_INPUTS, f->in_w, f->in_h, f->color, plain ? f->depth : nil, plain ? nil : f->depth, f->motion, t[MV], t[NEAR], t[FAR], t[LUMA + now]);
    UP_PASS(UP_HALF, (f->in_w + 1) / 2, (f->in_h + 1) / 2, t[FAR], t[FAR2]);
    if (f->flags & 0x20) UP_PASS(UP_TILES, (f->in_w + 31) / 32, (f->in_h + 31) / 32, t[LUMA + now]);
    UP_PASS(UP_LIGHT, 1, 1, given ? f->exposure : nil);
    s->threads = MTLSizeMake(1, 1, 1);
    UP_PASS(UP_CHANGE, f->in_w, f->in_h, t[LUMA + now], t[LUMA + last], t[MV], t[M0], t[M1], t[M2]);
    UP_PASS(UP_CHANGED, f->in_w / 2, f->in_h / 2, t[M0], t[M1], t[M2], t[CHANGED]);
    UP_PASS(UP_TRUST, f->in_w, f->in_h, t[MV], t[NEAR], marks ? f->reactive : nil, t[CHANGED], t[KEPT + last], t[KEPT + now], t[LUMA + now], t[TRUST], t[LOCKS]);
    UP_PASS(UP_STEADY, f->in_w, f->in_h, t[MV], t[TRUST], t[LUMA + now], t[PAST + last], t[PAST + now], t[RESTLESS]);
    UP_PASS(UP_GATHER, f->out_w, f->out_h, f->color, t[MV], t[TRUST], t[RESTLESS], t[FAR2], t[FULL + last], t[LOCKS], t[FULL + now]);
#undef UP_PASS
    up_finish_add(p, UP_FINISH, t[FULL + now], f->dst);
    if (!up_fill(p)) { was.out.x = 0; return NO; }
    if (retain) { for (int i = 0; i < ALL; i++) [retain addObject:t[i]]; for (int i = 0; i < 3; i++) [retain addObject:up_buf[i]]; }
    was.in = a->in; was.out = a->out; was.jitter = a->jitter; was.room = room; was.pre = pre; was.phases = a->phases; was.frame = a->frame; was.now = now;
    return YES;
}

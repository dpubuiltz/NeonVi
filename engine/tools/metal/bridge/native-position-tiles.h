// SPDX-License-Identifier: GPL-3.0-or-later
// By Texasforever48 (github.com/zidhuship/silvex, pull request 10), adapted for this engine.
// The positions a ray tracing build keeps for each geometry (K_RT_POSITIONS): many neighbouring copies in one dispatch.
#pragma once
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// The normal path accepts out-of-bounds and unmapped sources and reads
// missing words as zero. Specialize only when every read is known to fit,
// including the complete last uint containing a 16-bit index. The caller
// has already validated the output range and the length of the command.
// o = six K_RT_POSITIONS operands followed by thirteen geometry operands.
static inline int native_float3_eligible(const uint64_t *o, uint32_t vlimit, uint32_t ilimit)
{
    const uint64_t *g = o + 6;
    if ((g[2] != 12 && g[2] != 16) || g[3] != 30 || g[9] || g[6] > 2 || !o[4] || !g[7] ||
        !g[0] || !o[0] || g[0] == o[0] || g[4] == o[0] || (g[1] & 3) ||
        (o[5] && (o[5] == g[0] || (g[6] && o[5] == g[4])))) return 0;
    if ((o[1] & 15) || (o[2] & 3) || o[2] > UINT32_MAX ||
        o[3] > UINT32_MAX || o[4] > UINT32_MAX || g[7] > UINT32_MAX ||
        o[2] + 36 * (o[3] + g[7]) > UINT32_MAX) return 0;
    // Padded Float3 only reads xyz. Prove the last complete triple on the CPU
    // without relying on a final padding word or touching a GPU-written index.
    const uint64_t vend = (g[1] & 15) + g[2] * (o[4] - 1) + 12;
    if (vend > 4ull * vlimit || vend > UINT32_MAX) return 0;
    if (g[6] == 0) return 1;
    const unsigned size = (unsigned)g[6] * 2;
    const uint64_t iend = (g[5] & 15) + 3 * size * g[7];
    return g[4] && !(g[5] & (size-1)) && iend <= 4ull * ilimit && iend <= UINT32_MAX;
}

typedef struct { uint64_t base, bytes; } NativeIndexSource;
// rt.rs::write_copy records one K_RT_POSITIONS per geometry, after all of the
// build's decodes. Its output is a layer-private pool, not a title memory
// span. Never read the current contents on the CPU or cache data across jobs.
// Each tile covers <= 512 complete triangles with a uniform descriptor.
enum { NativePosWidth = 512, NativePosCapacity = 128, NativePosWords = 20 };
typedef struct {
    uint64_t vb, ib;
    uint32_t dst, last, count, layout;
} NativePositionTile;
_Static_assert(sizeof(NativePositionTile) == 32, "Metal position tile stride");

typedef struct {
    uint64_t lo, hi;
    unsigned jobs, groups, full, segments;
} NativePositionPlan;

static inline uint32_t native_position_limit(NativeIndexSource s, uint64_t offset)
{
    if (!s.base || (s.base & 3) || offset >= s.bytes || s.bytes > UINT64_MAX-s.base)
        return 0;
    uint64_t limit = (s.bytes - (offset & ~15ull)) / 4;
    return (uint32_t)(limit > 0x3fffffffull ? 0x3fffffffull : limit);
}

// Never cross a different opcode or pool, an unmapped source or an output
// hazard. Restrict the run to ascending, disjoint writes. Every vertex and
// index (including the last dword for 16-bit indices) must be accessible.
// The old runtime clamp and diagnostics still run on the GPU.
static inline NativePositionPlan native_position_plan(const uint64_t *w, uint64_t words,
    uint64_t bytes, NativePositionTile *tiles, NativeIndexSource (*resolve)(uint64_t))
{
    NativePositionPlan p = {0};
    const uint64_t *first = w;
    uint64_t vh = 0, ih = 0;
    NativeIndexSource vb = {0}, ib = {0};
    for (; words >= NativePosWords && p.groups < NativePosCapacity;
         words -= NativePosWords, w += NativePosWords) {
        if (w[0] != (33u | NativePosWords << 16) || !w[1] || w[1] != first[1]) break;
        const uint64_t *o = w+1, *g = o+6;
        if (!g[0] || !g[4] || (g[6] != 1 && g[6] != 2) || g[9] || g[3] != 30 ||
            (g[2] != 12 && g[2] != 16) || g[0] == o[0] || g[4] == o[0] ||
            (o[5] && (o[5] == o[0] || o[5] == g[0] || o[5] == g[4])) ||
            !g[7] || g[7] > (uint64_t)(NativePosCapacity - p.groups) * NativePosWidth ||
            o[1] > UINT32_MAX || o[2] > UINT32_MAX || o[3] > UINT32_MAX) break;
        const uint64_t lo = o[1] + o[2] + 36 * o[3], hi = lo + 36 * g[7];
        if (lo < p.hi || hi > bytes || hi > UINT32_MAX) break;
        if (vh != g[0]) vb = resolve(vh = g[0]);
        if (ih != g[4]) ib = resolve(ih = g[4]);
        if (!native_float3_eligible(o, native_position_limit(vb, g[1]),
                                       native_position_limit(ib, g[5]))) break;
        if (!p.jobs) p.lo = lo;
        p.hi = hi;
        ++p.jobs;
        // 512 triangles occupy exactly twelve 32-lane segments. Only the last
        // block of each geometry needs rounding. Use the command once here.
        p.full += (unsigned)g[7] / NativePosWidth;
        p.segments += ((unsigned)g[7] * 3u + 127u) >> 7;
        for (uint64_t t = 0; t < g[7]; t += NativePosWidth) {
            uint64_t left = g[7] - t;
            tiles[p.groups++] = (NativePositionTile){
                vb.base + g[1], ib.base + g[5] + 6*g[6]*t, (uint32_t)(lo + 36*t),
                (uint32_t)o[4]-1, (uint32_t)(left < NativePosWidth ? left : NativePosWidth),
                (uint32_t)((g[6] == 2) | ((g[2] == 16) << 1))
            };
        }
    }
    return p;
}

enum { NativePosQuadWidth = (3 * NativePosWidth + 3) / 4 };
_Static_assert(NativePosQuadWidth == 384, "four corners per thread");

typedef struct { unsigned groups, width; } NativePositionGrid;

// Quad PSO only. A 32-lane segment covers 128 corners. Each lane processes
// four corners or the scalar tail, so removing fully inactive segments never
// changes the reads, stores, diagnostic counts or descriptor order.
static inline NativePositionGrid native_position_trim(const NativePositionTile *tiles,
    unsigned groups)
{
    NativePositionGrid g = {groups, NativePosQuadWidth};
    if (!tiles || groups < 2 || groups > NativePosCapacity) return g;
    unsigned peak = 0;
    for (unsigned i = 0; i < groups; ++i) {
        unsigned n = tiles[i].count;
        if (!n || n > 4u * (NativePosQuadWidth - 32u) / 3u) return g;
        if (n > peak) peak = n;
    }
    g.width = ((3u * peak + 127u) >> 7) * 32u;
    return g;
}

// Repack only the disjoint tiles admitted by native_position_plan. Each tile
// stays intact and occupies ceil(3*count/128) whole 32-lane segments. Group
// width is still the widest tile's. The first grid.groups descriptors are group
// heads. All other descriptors are addressed in reverse order from the end
// of the SAME array. Always upload the original descriptor count.
//
// Head layout bits 0..1 retain the vertex/index formats. Bit 16+s marks the
// start of a follower at segment s. Bits 8..15 are its one-past-end index
// before subtracting the number of follower starts through this segment.
// Thus a full head needs neither a second descriptor nor a search.
_Static_assert(NativePosCapacity <= 255 && NativePosQuadWidth == 12*32,
               "packed position head encoding");
static inline NativePositionGrid native_position_pack_impl(NativePositionTile *tiles,
    unsigned groups, int selective)
{
    NativePositionGrid g = {groups, NativePosQuadWidth};
    if (!tiles || groups < 2 || groups > NativePosCapacity) return g;
    uint8_t bucket[13] = {0}, next[NativePosCapacity], order[NativePosCapacity];
    unsigned sizes = 0, small = 13, second = 13;
    for (unsigned i = groups; i; --i) {
        unsigned n = tiles[i-1].count;
        if (!n || n > NativePosWidth || tiles[i-1].layout > 3u) return g;
        unsigned s = (3u*n + 127u) >> 7;
        if (s < small) { second = small; small = s; }
        else if (s < second) second = s;
        next[i-1] = bucket[s];
        bucket[s] = (uint8_t)i;
        sizes |= 1u << s;
    }
    const unsigned peak = 31u - __builtin_clz(sizes);
    g.width = 32u * peak;
    if (small + second > peak) return g;

    // Largest remaining tile that fits, FIFO within each size. Each pass
    // consumes one complete tile. At most 12 buckets and 128 total tiles.
    unsigned heads = 0, end = groups;
    while (sizes) {
        unsigned room = peak, starts = 0, base = end;
        unsigned fits = sizes;
        do {
            unsigned s = 31u - __builtin_clz(fits);
            unsigned id = bucket[s] - 1u;
            bucket[s] = next[id];
            if (!bucket[s]) sizes &= ~(1u << s);
            if (room == peak) order[heads++] = (uint8_t)id;
            else {
                starts |= 1u << (peak - room);
                order[--end] = (uint8_t)id;
            }
            room -= s;
            fits = sizes & ((2u << room) - 1u);
        } while (fits);
        if (starts) tiles[order[heads-1]].layout |= (starts << 16) | (base << 8);
    }

    // Do not lower parallelism too far or pay for routing to save only a
    // handful of groups. Before permutation only leader metadata changed.
    if (selective && (heads < 40 || 5u*heads > 4u*groups)) {
        for (unsigned i=0;i<heads;++i) tiles[order[i]].layout &= 3u;
        return g;
    }

    // Permute in place, retiring each visited destination. No extra tile
    // storage in the encoder or TLAB and no changes to the source intervals.
    for (unsigned i = 0; i < groups; ++i) {
        if (order[i] == i) continue;
        NativePositionTile first = tiles[i];
        unsigned dst = i;
        while (order[dst] != i) {
            unsigned src = order[dst];
            tiles[dst] = tiles[src];
            order[dst] = (uint8_t)dst;
            dst = src;
        }
        tiles[dst] = first;
        order[dst] = (uint8_t)dst;
    }
    g.groups = heads;
    return g;
}

// Skip sorting if the sum of the rounded SIMD lengths already rules out
// a fifth of the launch. The full and tail counts are ordinary CPU metadata.
static inline NativePositionGrid native_position_select(NativePositionTile *tiles, NativePositionPlan p)
{
    if (!p.full) return native_position_trim(tiles,p.groups);
    if (p.groups < 50 || p.groups-p.full < 2 || p.segments*5u > p.groups*12u*4u)
        return (NativePositionGrid){p.groups,NativePosQuadWidth};
    return native_position_pack_impl(tiles,p.groups,1);
}

#ifdef __OBJC__
static inline NativeIndexSource native_index_source(uint64_t handle)
{
    __unsafe_unretained id<MTLBuffer> src = OBJ(handle);
    return (NativeIndexSource){src.gpuAddress, src.length};
}


static NSString *const NATIVE_POSITION_SOURCE =
    @"#include <metal_stdlib>\n"
    @"using namespace metal;\n"
    @"\n"
    @"// One descriptor per SIMD, no cross-lane exchange. Each thread expands four\n"
    @"// consecutive corners. Packed vectors require only scalar alignment.\n"
    @"struct Tile { ulong vb, ib; uint dst, last, count, layout; };\n"
    @"inline uint3 quad_xyz(const device uint *v, uint stride, uint i) {\n"
    @"    return uint3(*(const device packed_uint3 *)(v + i*stride));\n"
    @"}\n"
    @"inline uint quad_bad(uint3 p) {\n"
    @"    return uint(any(abs(as_type<float3>(p)) > 100000.0f));\n"
    @"}\n"
    @"#ifdef NATIVE_POSITION_PACKED\n"
    @"kernel void native_position_packed(device uchar *pool [[buffer(3)]],\n"
    @"#else\n"
    @"kernel void native_position_quads(device uchar *pool [[buffer(3)]],\n"
    @"#endif\n"
    @"    constant Tile *tiles [[buffer(4)]], device atomic_uint *diag [[buffer(5)]],\n"
    @"    uint j [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]]) {\n"
    @"    Tile a = tiles[j];\n"
    @"#ifdef NATIVE_POSITION_PACKED\n"
    @"    if (a.layout > 3u) {\n"
    @"        uint starts = (a.layout >> 16) & ((2u << (t >> 5)) - 1u);\n"
    @"        if (starts) {\n"
    @"            uint base = (a.layout >> 8) & 255u;\n"
    @"            a = tiles[base - popcount(starts)];\n"
    @"            t -= (31u - clz(starts)) << 5;\n"
    @"        }\n"
    @"    }\n"
    @"#endif\n"
    @"    uint k = 4u*t, end = 3u*a.count;\n"
    @"    if (k >= end) return;\n"
    @"    const device uint *v = (const device uint *)a.vb;\n"
    @"    uint stride = (a.layout & 2u) ? 4u : 3u;\n"
    @"    uint bad = 0u;\n"
    @"    if (k + 4u <= end) {\n"
    @"        uint4 idx;\n"
    @"        if (a.layout & 1u) idx = uint4(((const device packed_uint4 *)a.ib)[t]);\n"
    @"        else idx = uint4(ushort4(((const device packed_ushort4 *)a.ib)[t]));\n"
    @"        idx = min(idx, uint4(a.last));\n"
    @"        uint3 x = quad_xyz(v, stride, idx.x);\n"
    @"        uint3 y = quad_xyz(v, stride, idx.y);\n"
    @"        uint3 z = quad_xyz(v, stride, idx.z);\n"
    @"        uint3 w = quad_xyz(v, stride, idx.w);\n"
    @"        device packed_uint4 *d = (device packed_uint4 *)(pool + a.dst) + 3u*t;\n"
    @"        d[0] = packed_uint4(uint4(x,y.x));\n"
    @"        d[1] = packed_uint4(uint4(y.yz,z.xy));\n"
    @"        d[2] = packed_uint4(uint4(z.z,w));\n"
    @"        bad = quad_bad(x) + quad_bad(y) + quad_bad(z) + quad_bad(w);\n"
    @"    } else {\n"
    @"        device packed_uint3 *d = (device packed_uint3 *)(pool + a.dst);\n"
    @"        for (uint i = k; i < end; ++i) {\n"
    @"            uint id;\n"
    @"            if (a.layout & 1u) id = ((const device uint *)a.ib)[i];\n"
    @"            else id = uint(((const device ushort *)a.ib)[i]);\n"
    @"            uint3 bits = quad_xyz(v, stride, min(id,a.last));\n"
    @"            d[i] = packed_uint3(bits);\n"
    @"            bad += quad_bad(bits);\n"
    @"        }\n"
    @"    }\n"
    @"    if (bad) atomic_fetch_add_explicit(diag+5,bad,memory_order_relaxed);\n"
    @"}\n";

// The two kernels: a tile for each group, and several short tiles in a group. Without either, nil: every geometry
// is then copied by a dispatch of its own, as before. WINMAC_RT_POS_TILES=0 asks for that.
typedef struct { __unsafe_unretained id<MTLComputePipelineState> plain, packed; } NativePositionPipelines;
static NativePositionPipelines native_position_pipelines(id<MTLDevice> gpu)
{
    static dispatch_once_t once;
    static id<MTLComputePipelineState> made[2];
    dispatch_once(&once, ^{
        const char *enable = getenv("WINMAC_RT_POS_TILES");
        // The kernels count on 32 lanes, and were compared with the one they stand in for on this family only.
        if ((enable && !strcmp(enable, "0")) || winmac_family(gpu) != 1010 || !gpu.hasUnifiedMemory) return;
        MTLCompileOptions *opts = [MTLCompileOptions new];
        opts.mathMode = MTLMathModeSafe;
        for (int i = 0; i < 2; i++) {
            NSError *err = nil;
            NSString *text = i ? [@"#define NATIVE_POSITION_PACKED 1\n" stringByAppendingString:NATIVE_POSITION_SOURCE] : NATIVE_POSITION_SOURCE;
            id<MTLLibrary> lib = [gpu newLibraryWithSource:text options:opts error:&err];
            id<MTLFunction> fn = [lib newFunctionWithName:i ? @"native_position_packed" : @"native_position_quads"];
            id<MTLComputePipelineState> p = fn ? [gpu newComputePipelineStateWithFunction:fn error:&err] : nil;
            if (p && p.threadExecutionWidth == 32 && p.maxTotalThreadsPerThreadgroup >= NativePosQuadWidth) made[i] = p;
            else fprintf(stderr, "winmac_metal: ray tracing positions, %s kernel unavailable: %s\n", i ? "packed" : "tile",
                         err.localizedDescription.UTF8String ?: "unsupported threadgroup");
            if (!made[0]) return;
        }
    });
    return (NativePositionPipelines){made[0], made[1]};
}
#endif

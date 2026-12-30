// SPDX-License-Identifier: GPL-3.0-or-later
// Plain index tiles adapted from Texasforever48's pull request 10.
#pragma once
#include <stdint.h>

enum { NativeIndexWidth = 512, NativeIndexCapacity = 64, NativeIndexWords = 10 };
typedef struct { uint32_t src, dst, count, most; } NativeIndexTile;
_Static_assert(sizeof(NativeIndexTile) == 16, "Metal index tile stride");
typedef struct { unsigned jobs, groups, width; uint64_t end; } NativeIndexPlan;

// Skip descriptor construction if even the first two commands cannot fit.
static inline int native_index_pair_fits(uint64_t a, uint64_t b)
{
    if (!a || !b || a > NativeIndexCapacity * NativeIndexWidth) return 0;
    uint64_t groups = (a + NativeIndexWidth - 1) / NativeIndexWidth;
    return b <= (NativeIndexCapacity - groups) * NativeIndexWidth;
}

// rt.rs gives each build call its own decode buffer. Take whole commands from one source, in order,
// stopping at a change of pass or an unproven read or write. At most 1 KiB of descriptors.
static inline NativeIndexPlan native_index_plan(const uint64_t *w, uint64_t words,
    uint64_t src_bytes, uint64_t dst_bytes, NativeIndexTile *tiles)
{
    NativeIndexPlan p = {0};
    const uint64_t *first = w;
    for (; words >= NativeIndexWords; w += NativeIndexWords, words -= NativeIndexWords) {
        const uint64_t *o = w + 1;
        if (w[0] != (32u | NativeIndexWords << 16) || (o[0] != 2 && o[0] != 3) ||
            o[0] != first[1] || !o[1] || o[1] != first[2] || !o[3] || o[3] != first[4] ||
            o[1] == o[3] || o[1] == o[8] || o[3] == o[8] || !o[5] ||
            o[5] > (NativeIndexCapacity - p.groups) * NativeIndexWidth ||
            o[2] > UINT32_MAX || o[4] > UINT32_MAX || o[7] > UINT32_MAX) break;
        // The decoder reads whole words. An odd 16-bit count writes a zero triangle after the last.
        const uint64_t stride = o[0] == 2 ? 6 : 12;
        const uint64_t read = (o[2] + stride * o[5] + 3) & ~3ull;
        const uint64_t end = o[4] + 12 * (o[0] == 2 ? (o[5] + 1) / 2 : o[5]);
        if (o[2] % (stride / 3) || o[4] % 4 || o[4] < p.end || read > src_bytes ||
            read > UINT32_MAX || end > dst_bytes || end > UINT32_MAX) break;
        for (uint64_t t = 0; t < o[5]; t += NativeIndexWidth) {
            unsigned n = (unsigned)(o[5] - t);
            if (n > NativeIndexWidth) n = NativeIndexWidth;
            if (n > p.width) p.width = n;
            tiles[p.groups++] = (NativeIndexTile){
                (uint32_t)(o[2] + stride * t), (uint32_t)(o[4] + stride * t), n, (uint32_t)o[7]
            };
        }
        p.end = end;
        ++p.jobs;
    }
    p.width = (p.width + 31u) & ~31u;
    return p;
}

#ifdef __OBJC__
// One thread per triangle. Only the final tile can need padding, which never reads the source.
static id<MTLComputePipelineState> native_index_pipeline(id<MTLDevice> gpu, unsigned wide)
{
    static dispatch_once_t once[2];
    static id<MTLComputePipelineState> made[2];
    dispatch_once(&once[wide], ^{
        if (silvex_family(gpu) != 1010 || !gpu.hasUnifiedMemory) return;
        NSString *source =
            @"#include <metal_stdlib>\n"
            @"using namespace metal;\n"
            @"struct Tile { uint src, dst, count, most; };\n"
            @"kernel void native_indices(const device uchar *src [[buffer(0)]], device uchar *out [[buffer(1)]],\n"
            @"    constant Tile *tiles [[buffer(2)]], device atomic_uint *diag [[buffer(3)]],\n"
            @"    uint j [[threadgroup_position_in_grid]], uint t [[thread_index_in_threadgroup]]) {\n"
            @"    Tile a = tiles[j];\n"
            @"    if (t >= a.count + (WIDE ? 0u : (a.count & 1u))) return;\n"
            @"    uint3 v = uint3(0u);\n"
            @"    if (t < a.count) {\n"
            @"        v = uint3(((const device Triple *)(src + a.src))[t]);\n"
            @"        if (a.most && any(v >= uint3(a.most))) {\n"
            @"            atomic_fetch_add_explicit(diag + WIDE, 1u, memory_order_relaxed);\n"
            @"            v = uint3(0u);\n"
            @"        }\n"
            @"    }\n"
            @"    ((device Triple *)(out + a.dst))[t] = Triple(v);\n"
            @"}\n";
        NSError *err = nil;
        MTLCompileOptions *opts = [MTLCompileOptions new];
        opts.preprocessorMacros = @{@"WIDE": @(wide), @"Triple": wide ? @"packed_uint3" : @"packed_ushort3"};
        id<MTLLibrary> lib = [gpu newLibraryWithSource:source options:opts error:&err];
        id<MTLFunction> fn = [lib newFunctionWithName:@"native_indices"];
        id<MTLComputePipelineState> p = fn ? [gpu newComputePipelineStateWithFunction:fn error:&err] : nil;
        if (p && p.threadExecutionWidth == 32 && p.maxTotalThreadsPerThreadgroup >= NativeIndexWidth) made[wide] = p;
        else fprintf(stderr, "silvex_metal: index tiles unavailable: %s\n",
                     err.localizedDescription.UTF8String ?: "unsupported threadgroup");
    });
    return made[wide];
}
#endif

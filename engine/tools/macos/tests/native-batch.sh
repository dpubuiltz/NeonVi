#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# tools/metal/bridge/native-batch.h and native-position-tiles.h (Texasforever48, github.com/zidhuship/silvex, pull request 10):
# 1. on the CPU, that joined fills write the same bytes, repeated clears end at a barrier, raster changes are complete, and
#    a run of positions or indices ends at the first command that is not proven to fit;
# 2. on the GPU, through the bridge's own submit: the positions and decoded indices of many geometries against
#    what the CPU works out. The first argument is a bridge folder (default target/metal).
set -eu
root="$(cd "$(dirname "$0")/../../.." && pwd)"
bridge="${1:-$root/target/metal}"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/native-batch.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/cpu.c" <<'C'
#include <assert.h>
#include <stdio.h>
#include <stdint.h>
enum { K_BARRIER = 2, K_DRAW = 14, K_DRAW_INDEXED = 15, K_DRAW_MESH = 16 };
#include "native-batch.h"
#include "native-position-tiles.h"
#include "native-index-tiles.h"
enum { FILL = 4 + (5 << 16), CLEAR = 25 + (8 << 16), BARRIER = K_BARRIER + (1 << 16), POS = 33 + (20 << 16), POOL = 1 << 22 };
static unsigned seed = 137;
static unsigned next(void) { return (seed = 1664525u * seed + 1013904223u) >> 8; }
static NativeIndexSource resolve(uint64_t h)
{
    return h == 1 ? (NativeIndexSource){1ull << 32, 65536} : h == 2 ? (NativeIndexSource){1ull << 33, 65536} : (NativeIndexSource){0};
}
static void fills(void)
{
    unsigned joined = 0;
    for (int trial = 0; trial < 10000; trial++) {
        uint64_t cmd[5 * 96]; unsigned n = 0;
        uint8_t want[3][256] = {{0}}, got[3][256] = {{0}};
        for (int j = 0; j < 96; j++) {
            if (next() % 13 == 0) { cmd[n++] = BARRIER; continue; }
            unsigned h = 1 + next() % 2, len = 1 + next() % 24, at = next() % (257 - len), v = next() % 256;
            if (n >= 5 && cmd[n - 5] == FILL && next() % 3 == 0 && cmd[n - 3] + cmd[n - 2] + len <= 256) {
                h = (unsigned)cmd[n - 4]; at = (unsigned)(cmd[n - 3] + cmd[n - 2]); v = (unsigned)cmd[n - 1];
            }
            cmd[n++] = FILL; cmd[n++] = h; cmd[n++] = at; cmd[n++] = len; cmd[n++] = v;
        }
        for (unsigned p = 0; p < n;) {
            if (cmd[p] == BARRIER) { p++; continue; }
            FillRun r = native_fill_run(cmd + p, n - p);
            assert(r.extra_words % 5 == 0 && p + r.extra_words + 5 <= n && r.offset + r.bytes <= 256);
            memset(got[cmd[p + 1]] + r.offset, (int)cmd[p + 4], r.bytes);
            for (unsigned i = p; i <= p + r.extra_words; i += 5) {
                assert(cmd[i] == FILL);
                memset(want[cmd[i + 1]] + cmd[i + 2], (int)cmd[i + 4], cmd[i + 3]);
            }
            assert(!memcmp(got, want, sizeof got));
            joined += (unsigned)r.extra_words / 5;
            p += 5 + (unsigned)r.extra_words;
        }
    }
    assert(joined);
    uint64_t far[] = {FILL, 1, UINT64_MAX - 5, 4, 0, FILL, 1, UINT64_MAX - 1, 8, 0};
    assert(!native_fill_run(far, 10).extra_words);
    uint64_t gap[] = {FILL, 1, 0, 8, 0, FILL, 1, 9, 8, 0};
    assert(!native_fill_run(gap, 10).extra_words);
    gap[7] = 8;
    assert(native_fill_run(gap, 10).extra_words == 5 && !native_fill_run(gap, 9).extra_words);
}
static void others(void)
{
    uint64_t c[24] = {0};
    for (int i = 0; i < 24; i += 8) { c[i] = CLEAR; c[i + 1] = 3; c[i + 2] = 9; }
    assert(native_duplicate_clear_words(c, 24) == 16 && native_duplicate_clear_words(c, 23) == 8);
    c[8 + 7] = 1; assert(!native_duplicate_clear_words(c, 24)); c[8 + 7] = 0;
    c[8] = BARRIER; assert(!native_duplicate_clear_words(c, 24)); c[8] = CLEAR;
    c[1] = c[9] = 10; assert(!native_duplicate_clear_words(c, 24)); // it multiplies: twice is not once
    const unsigned bit[] = {NB_CULL, NB_WIND, NB_FILL, NB_BIAS, NB_BIAS, NB_BIAS, NB_CLIP};
    for (unsigned mask = 0; mask < 128; mask++) {
        uint64_t cur[7] = {0}, want[7] = {0};
        for (int k = 0; k < 7; k++) if (mask & (1u << k)) want[k] = UINT64_MAX - k;
        unsigned f = native_raster_changes(cur, want);
        assert(!f == !mask);
        for (int k = 0; k < 7; k++) if (f & bit[k]) cur[k] = want[k];
        assert(!memcmp(cur, want, sizeof cur));
    }
    uint64_t d[] = {1, 1, 1, 1, 1, 1, 1, 1};
    assert(!native_empty_draw(K_DRAW, 6, d) && !native_empty_draw(K_DRAW_INDEXED, 9, d) && !native_empty_draw(K_DRAW_MESH, 7, d));
    d[2] = 0;
    assert(native_empty_draw(K_DRAW, 6, d) && native_empty_draw(K_DRAW_MESH, 7, d) && !native_empty_draw(K_DRAW_INDEXED, 9, d));
    assert(!native_empty_draw(K_DRAW, 5, d)); // a wrong length stays an error
}
static void positions(void)
{
    uint64_t w[60] = {0};
    for (int j = 0; j < 3; j++) {
        uint64_t *c = w + 20 * j, v[] = {POS, 3, 0, 20000u * j, 0, 100, 0, 1, 16, 16, 30, 2, 32, 1, 512};
        memcpy(c, v, sizeof v);
    }
    NativePositionTile t[NativePosCapacity];
    assert(native_position_plan(w, 60, POOL, t, resolve).jobs == 3);
    const struct { int word; uint64_t v; } bad[] = {{0, 0}, {0, 33 + (19 << 16)}, {1, 0}, {1, 4}, {2, 1}, {2, UINT64_MAX}, {3, 2},
        {3, UINT64_MAX}, {3, 0}, {4, UINT64_MAX}, {5, 0}, {5, 100000}, {6, 1}, {6, 2}, {6, 3}, {7, 0}, {7, 3}, {7, 9}, {8, 2}, {8, 65536},
        {9, 8}, {10, 25}, {11, 0}, {11, 9}, {12, 1}, {12, 65536}, {13, 0}, {13, 3}, {14, 0}, {14, UINT64_MAX}, {16, 5}};
    for (unsigned i = 0; i < sizeof bad / sizeof *bad; i++) {
        uint64_t *p = w + 20 + bad[i].word, old = *p;
        *p = bad[i].v;
        assert(native_position_plan(w, 60, POOL, t, resolve).jobs == 1);
        *p = old;
    }
    for (int n = 0; n <= 60; n++) assert((int)native_position_plan(w, n, POOL, t, resolve).jobs == n / 20);
    assert(!native_position_plan(w, 60, 36 * 512 - 1, t, resolve).jobs);
}
static void indices(void)
{
    enum { D = 32 | 10 << 16, FULL = NativeIndexCapacity * NativeIndexWidth };
    assert(native_index_pair_fits(FULL - 512, 512) && !native_index_pair_fits(FULL - 511, 1));
    uint64_t w[] = {D, 2, 1, 2, 3, 0, 513, 0, 42, 0, D, 2, 1, 0, 3, 3084, 1, 0, 0, 0};
    NativeIndexTile t[NativeIndexCapacity];
    NativeIndexPlan p = native_index_plan(w, 20, 3082, 3096, t);
    assert(p.jobs == 2 && p.groups == 3 && p.width == 512 && p.end == 3096);
    assert(t[1].src == 3074 && t[1].dst == 3072 && t[1].count == 1 && t[1].most == 42);
    const struct { unsigned word; uint64_t value; } bad[] = {
        {0, BARRIER}, {1, 3}, {2, 2}, {3, 1}, {3, 3076}, {4, 1}, {5, 3080}, {5, UINT64_MAX},
        {6, 0}, {6, UINT64_MAX}, {9, 1}
    };
    for (unsigned i = 0; i < sizeof bad / sizeof *bad; ++i) {
        uint64_t *v = w + 10 + bad[i].word, saved = *v;
        *v = bad[i].value;
        assert(native_index_plan(w, 20, 3082, 3096, t).jobs == 1);
        *v = saved;
    }
    assert(native_index_plan(w, 19, 3082, 3096, t).jobs == 1);
}
int main(void) { fills(); others(); positions(); indices(); puts("native-batch: CPU checks passed"); }
C
cc -std=c11 -O1 -fsanitize=address,undefined -Wall -Wno-unused-function -I"$root/tools/metal/bridge" "$tmp/cpu.c" -o "$tmp/cpu"
"$tmp/cpu"

[ "$(uname -m)" = arm64 ] && [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 26 ] || { echo "native-batch: no Metal 4 here, GPU part left out"; exit 0; }
{
    cat <<'C'
#import <Foundation/Foundation.h>
#include <dlfcn.h>
typedef uint64_t u64;
C
    sed -n '/^#define ABI /p; /^struct init_args /p; /^struct submit_args /p; /^struct wait_args /p; /^struct new_buffer_args /p' "$root/tools/macos/metal-bridge.sh"
    cat <<'C'
typedef uint32_t (*entry)(void *);
enum { JOBS = 90, STEP = 65536, POOL = STEP * JOBS, VERTS = 3000, ROUNDS = 60 };
static entry *calls;
static struct new_buffer_args vb = {.len = 65536}, ib = {.len = 65536}, pool = {.len = POOL};
static uint8_t want[POOL];
static _Atomic u64 comp, errs, busy;
#define BYTES(b) ((uint8_t *)(uintptr_t)(b).cpu)
static void fail(const char *s) { fprintf(stderr, "native-batch: %s\n", s); exit(1); }
static double send(u64 *w, u64 n)
{
    u64 before = busy;
    struct submit_args a = {.stream = (u64)(uintptr_t)w, .words = n};
    if (calls[7](&a) || !a.ok) fail("a submission was refused");
    struct wait_args s = {.serial = a.serial, .timeout_ms = 5000};
    calls[8](&s);
    if (s.done < a.serial || errs) fail("the GPU did not finish");
    for (int i = 0; i < 200 && busy == before; i++) usleep(100);
    return (double)(busy - before) / 1e3;
}
static int order(const void *a, const void *b) { double x = *(double *)a, y = *(double *)b; return (x > y) - (x < y); }
int main(int argc, char **argv)
{
    void *lib = dlopen(argv[1], RTLD_NOW);
    calls = lib ? (entry *)dlsym(lib, "__wine_unix_call_funcs") : NULL;
    if (!calls) fail("no bridge");
    struct init_args ia = {.abi = ABI, .completion = (u64)(uintptr_t)&comp, .errors = (u64)(uintptr_t)&errs, .gpu_ns = (u64)(uintptr_t)&busy};
    if (calls[0](&ia) || !ia.ok) fail("no Metal");
    calls[16](&vb); calls[16](&ib); calls[16](&pool);
    if (!vb.ok || !ib.ok || !pool.ok) fail("no buffers");
    srandom(7);
    for (int i = 0; i < 16384; i++) ((float *)BYTES(vb))[i] = (float)(random() % 200000) / 100.0f - 1000.0f;
    ((float *)BYTES(vb))[100] = 2e6f; // counted, and copied all the same
    for (int i = 0; i < 32768; i++) ((uint16_t *)BYTES(ib))[i] = (uint16_t)(random() % (VERTS + 50));
    static u64 w[JOBS * 20 + 8];
    u64 n = 0;
    for (int j = 0; j < JOBS; j++) {
        // Every 13th has no indices, which no tile takes: the kernel of one geometry follows a packed one, and the other way round.
        const int plain = j % 13 == 12, size = plain ? 0 : j % 2 ? 4 : 2, stride = j % 4 < 2 ? 12 : 16;
        const unsigned tris = plain ? 100 : j % 5 == 4 ? 1 + (unsigned)j * 7 : 513, first = j % 3;
        const u64 voff = 4 * (j % 7), ioff = 4 * (j % 9), area = 4 + (u64)STEP * j;
        u64 c[20] = {33 | 20 << 16, pool.handle, 0, area, first, VERTS, 0, vb.handle, voff, stride, 30,
                     plain ? 0 : ib.handle, ioff, size / 2, tris};
        memcpy(w + n, c, sizeof c); n += 20;
        for (unsigned k = 0; k < 3 * tris; k++) {
            uint32_t v = k;
            if (size) { v = 0; memcpy(&v, BYTES(ib) + ioff + size * k, size); }
            if (v > VERTS - 1) v = VERTS - 1;
            memcpy(want + area + 36 * first + 12 * k, BYTES(vb) + voff + stride * v, 12);
        }
    }
    double us[ROUNDS];
    for (int r = 0; r < ROUNDS; r++) {
        memset(BYTES(pool), 0, POOL);
        us[r] = send(w, n);
        if (memcmp(BYTES(pool), want, POOL)) fail("the positions differ from the CPU's");
    }
    // A tiled run and then a single decode of the same pass from a different buffer.
    for (int pass = 2; pass <= 3; ++pass) {
        unsigned size = pass == 2 ? 2 : 4;
        memset(BYTES(pool), 0x55, POOL);
        memset(want, 0x55, POOL);
        for (unsigned j = 0; j < 3; ++j) {
            unsigned count = j == 0 ? 513 : 1, dst = 4 + j * STEP, stride = 3 * size;
            struct new_buffer_args src = j == 2 ? vb : ib;
            u64 c[] = {32 | 10 << 16, pass, src.handle, size, pool.handle, dst, count, 0, j == 1 ? 1 : 0, 0};
            memcpy(w + 10 * j, c, sizeof c);
            if (pass == 2) memset(want + dst + stride * count, 0, stride);
            if (j == 1) memset(want + dst, 0, stride);
            else memcpy(want + dst, BYTES(src) + size, stride * count);
        }
        send(w, 30);
        if (memcmp(BYTES(pool), want, POOL)) fail("decoded indices or padding differ");
    }
    // Joined fills through the same way in.
    u64 f[] = {4 | 5 << 16, pool.handle, 64, 64, 5, 4 | 5 << 16, pool.handle, 0, 64, 5, 4 | 5 << 16, pool.handle, 128, 4, 5, 4 | 5 << 16, pool.handle, 100, 8, 9};
    memset(BYTES(pool), 0, 256);
    send(f, 20);
    for (int i = 0; i < 256; i++) if (BYTES(pool)[i] != (i >= 100 && i < 108 ? 9 : i < 132 ? 5 : 0)) fail("the joined fills differ");
    qsort(us, ROUNDS, sizeof *us, order);
    printf("native-batch: %s, %d geometries the same as the CPU's, %d times; GPU median %.0f us\n", argv[2], JOBS, ROUNDS, us[ROUNDS / 2]);
    fflush(NULL); _exit(0);
}
C
} > "$tmp/gpu.m"
/usr/bin/clang -arch arm64 -O1 -w -fobjc-arc -framework Foundation "$tmp/gpu.m" -o "$tmp/gpu"
for tiles in 0 1 0 1; do
    SVX_RT_POS_TILES=$tiles SVX_METAL4_CMD=1 SVX_METAL_NO_CACHE=1 \
        "$tmp/gpu" "$bridge/arm64-unix/silvex_metal.dylib" "$([ $tiles = 1 ] && echo tiles || echo 'one by one')" 2> "$tmp/log" || { cat "$tmp/log"; exit 1; }
    ! grep -qE 'mtl4 .* failed|MTL4CommandQueueError|unavailable' "$tmp/log" || { cat "$tmp/log"; exit 1; }
    [ $tiles = 0 ] || {
        grep 'ray tracing positions:' "$tmp/log" || {
            [ "$("$bridge/gpu-family")" != 1010 ] || { echo "native-batch: the tiles were not used" >&2; exit 1; }
            echo "native-batch: this GPU keeps one dispatch for each geometry"
        }
    }
done

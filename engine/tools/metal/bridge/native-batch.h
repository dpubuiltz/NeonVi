// SPDX-License-Identifier: GPL-3.0-or-later
// By Texasforever48 (github.com/zidhuship/silvex, pull request 10), adapted for this engine.
// Work that changes nothing, found in the commands before Metal is called: draws of nothing, joined fills, repeated
// clears and raster states that are set already.
#pragma once
#include <stdint.h>
#include <string.h>

// Malformed lengths are left to the normal decoder's error handling.
static inline int native_empty_draw(uint64_t kind, uint64_t len, const uint64_t *o)
{
    switch (kind) {
    case K_DRAW:         return len==6 && (!o[2] || !o[3]);
    case K_DRAW_INDEXED: return len==9 && (!o[1] || !o[5]);
    case K_DRAW_MESH:    return len==7 && (!o[0] || !o[1] || !o[2]);
    default:             return 0;
    }
}

// Each bit corresponds to one Metal setter. Bias, slope and clamp share one.
enum { NB_CULL=1, NB_WIND=2, NB_FILL=4, NB_BIAS=8, NB_CLIP=16, NB_ALL=31 };
static inline unsigned native_raster_changes(const uint64_t *a, const uint64_t *b)
{
    return (a[0]!=b[0] ? NB_CULL : 0) | (a[1]!=b[1] ? NB_WIND : 0) |
           (a[2]!=b[2] ? NB_FILL : 0) | (a[3]!=b[3] || a[4]!=b[4] || a[5]!=b[5] ? NB_BIAS : 0) |
           (a[6]!=b[6] ? NB_CLIP : 0);
}

typedef struct { uint64_t offset, bytes, extra_words; } FillRun;

// Whether the next command is the same kind and whole. Never reads past this submission or crosses a barrier.
static inline int native_run_next(const uint64_t *cmd, uint64_t left, uint64_t n)
{
    return left >= 2*n && cmd[n] == cmd[0];
}

// Fills that touch or overlap, of one buffer with one byte: their union has no holes, so one fill does them all.
static inline FillRun native_fill_run(const uint64_t *cmd, uint64_t left)
{
    FillRun run = {cmd[2], cmd[3], 0};
    if (!cmd[1] || !run.bytes || cmd[4] > 255 || cmd[2] > UINT64_MAX-run.bytes) return run;
    uint64_t end = run.offset + run.bytes;
    while (native_run_next(cmd+run.extra_words, left-run.extra_words, 5)) {
        const uint64_t *next = cmd + run.extra_words + 5;
        if (next[1] != cmd[1] || next[4] != cmd[4] || !next[3] || next[2] > UINT64_MAX-next[3]) break;
        const uint64_t hi = next[2] + next[3];
        if (next[2] > end || hi < run.offset) break;
        if (next[2] < run.offset) run.offset = next[2];
        if (hi > end) end = hi;
        run.bytes = end - run.offset;
        run.extra_words += 5;
    }
    return run;
}

// The words of the same clear, repeated. Mode 10 multiplies what is there, so a repeat of it is not the same.
static inline uint64_t native_duplicate_clear_words(const uint64_t *cmd, uint64_t left)
{
    uint64_t extra = 0;
    if (cmd[1] >= 10 || !cmd[2]) return 0;
    while (native_run_next(cmd+extra, left-extra, 8) && !memcmp(cmd+1, cmd+extra+9, 7*sizeof *cmd)) extra += 8;
    return extra;
}

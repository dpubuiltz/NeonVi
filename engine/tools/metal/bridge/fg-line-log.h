// SPDX-License-Identifier: GPL-3.0-or-later
// `SVX_FG_LINE_LOG=1` (off unless set): every 5 seconds a line of what became of the pictures given to the thread of
// fg-line.h. Shown, left out and by which rule, how far apart they came to the screen, and what was waited for.
#pragma once

static BOOL fg_line_log_on(void)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("SVX_FG_LINE_LOG"); on = e && !strcmp(e, "1"); }
    return on;
}

// `SVX_FG_LINE_DRAWN`: 0 (default) a made picture is left out when more than a rendered frame's worth was given to the
// thread; 1 when more than that is drawn. A test, with the log only: 2 the two in turn, 5 seconds each, and a larger number
// so many turns with made pictures in them and then as 1.
static int fg_line_drawn_mode(void)
{
    static int mode = -1;
    if (mode < 0) {
        const char *e = getenv("SVX_FG_LINE_DRAWN");
        int m = e ? atoi(e) : 0;
        m = m == 1 || (m > 1 && fg_line_log_on()) ? m : 0;
        if (m) fprintf(stderr, "silvex_metal: only drawn pictures count as waiting for the screen (SVX_FG_LINE_DRAWN=%d)\n", m);
        mode = m;
    }
    return mode;
}
// SVX_FG_LINE_LOG=2: a line for every picture with the moment of each step in ms: given to the thread, drawn on the GPU
// (begin, end), its turn, its drawable there, copied on the GPU (begin, end), on the screen; and the wait asked for.
struct fg_line_times { u64 value; int made; double given, turn, got, copy0, copy1, shown, apart; };
static struct fg_line_times fg_pic_times[256];
static struct { _Atomic u64 value; double begin, end; } fg_pic_drawn[256];
static int fg_line_each(void)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("SVX_FG_LINE_LOG"); on = e && atoi(e) == 2; }
    return on;
}
static void fg_line_drawn_at(u64 value, double begin, double end)
{
    if (!value || !fg_line_each()) return;
    fg_pic_drawn[value & 255].begin = begin; fg_pic_drawn[value & 255].end = end;
    atomic_store(&fg_pic_drawn[value & 255].value, value);
}
static void fg_line_print(u64 value)
{
    static double base;
    const struct fg_line_times p = fg_pic_times[value & 255];
    if (p.value != value) return;
    if (!base) base = p.given;
    const BOOL has = atomic_load(&fg_pic_drawn[value & 255].value) == value;
#define FG_MS(t) ((t) > 0 ? ((t) - base) * 1e3 : -1.0)
    fprintf(stderr, "silvex_metal: pic %llu %c given %.1f drawn %.1f %.1f turn %.1f got %.1f copy %.1f %.1f shown %.1f apart %.1f\n", value, p.made ? 'm' : 'r', FG_MS(p.given),
            has ? FG_MS(fg_pic_drawn[value & 255].begin) : -1.0, has ? FG_MS(fg_pic_drawn[value & 255].end) : -1.0, FG_MS(p.turn), FG_MS(p.got), FG_MS(p.copy0), FG_MS(p.copy1), FG_MS(p.shown), p.apart * 1e3);
#undef FG_MS
}

static _Atomic int fg_line_turn;    // the test: 1 while only drawn ones count
static BOOL fg_line_drawn_now(void)
{
    int mode = fg_line_drawn_mode();
    return mode == 1 || (mode > 1 && atomic_load(&fg_line_turn));
}

struct fg_line_tally {
    int real, per[3];                   // rendered frames shown, and those with 1, 2, 3 or more pictures
    int made, out;                      // made pictures given, and left out
    int given, drawn, unborn;           // late by the count of given ones; of drawn ones; by the first, itself not drawn yet
    double texture, texture_most, drawable, drawable_most;  // ms: the worker's wait for a texture, this thread's for a drawable
    int gap[9], gaps, never;            // refreshes between two pictures on the screen; given to it and never on it
    double gap_sum, gap_most;
    int timed; double delay, delay_most;    // ms from the title's present to the screen, of rendered frames
};
static struct fg_line_tally fg_line_tally;  // guarded by the lock below
static os_unfair_lock fg_line_tally_lock = OS_UNFAIR_LOCK_INIT;
static double fg_line_seen_at;              // the same

static void fg_line_log_texture(u64 since)
{
    double ms = (double)(now_ns() - since) * 1e-6;
    os_unfair_lock_lock(&fg_line_tally_lock);
    fg_line_tally.texture += ms;
    if (ms > fg_line_tally.texture_most) fg_line_tally.texture_most = ms;
    os_unfair_lock_unlock(&fg_line_tally_lock);
}

// Before `shown` is presented.
static void fg_line_log_screen(id<MTLDrawable> shown, u64 began)
{
    [shown addPresentedHandler:^(id<MTLDrawable> d) {
        const double at = d.presentedTime, refresh = fg_refresh();
        os_unfair_lock_lock(&fg_line_tally_lock);
        struct fg_line_tally *t = &fg_line_tally;
        if (at <= 0) t->never++;
        else {
            double gap = at - fg_line_seen_at;
            if (fg_line_seen_at > 0 && gap > 0 && gap < 2) {
                int k = (int)lrint(gap / refresh);
                t->gap[k > 8 ? 8 : k]++;
                t->gaps++;
                t->gap_sum += gap;
                if (gap > t->gap_most) t->gap_most = gap;
            }
            if (at > fg_line_seen_at) fg_line_seen_at = at;
            double ms = began ? at * 1e3 - (double)began * 1e-6 : 0;
            if (ms > 0 && ms < 2000) { t->timed++; t->delay += ms; if (ms > t->delay_most) t->delay_most = ms; }
        }
        os_unfair_lock_unlock(&fg_line_tally_lock);
    }];
}

// One picture, by the thread. `given`, `drawn`: late by the one rule and the other. `unborn`: not drawn itself when looked at.
static void fg_line_log_one(BOOL made, BOOL shown, BOOL given, BOOL drawn, BOOL unborn, double drawable_ms)
{
    static int run;         // made ones shown since the last rendered one; this thread's
    static u64 since;       // the same
    os_unfair_lock_lock(&fg_line_tally_lock);
    struct fg_line_tally *t = &fg_line_tally;
    t->drawable += drawable_ms;
    if (drawable_ms > t->drawable_most) t->drawable_most = drawable_ms;
    if (made) {
        t->made++;
        if (given) t->given++;
        if (drawn) t->drawn++;
        if (given && unborn) t->unborn++;
        if (shown) run++; else t->out++;
    } else if (shown) {
        t->real++;
        t->per[run > 2 ? 2 : run]++;
        run = 0;
    }
    struct fg_line_tally had = *t;
    u64 now = now_ns();
    double s = since ? (double)(now - since) * 1e-9 : 0;
    BOOL say = !made && (!since || s >= 5);
    if (say) *t = (struct fg_line_tally){0};
    os_unfair_lock_unlock(&fg_line_tally_lock);
    if (!say) return;
    since = now;
    if (s > 0 && had.real)
        fprintf(stderr, "silvex_metal: fg line rule=%s s=%.2f real=%.2f pictures=%.2f ones=%d twos=%d threes=%d made=%d out=%d "
                "late_given=%d late_drawn=%d unborn=%d texture_ms=%.2f most=%.1f drawable_ms=%.2f most=%.1f "
                "gaps=%d,%d,%d,%d,%d,%d,%d,%d,%d gap_ms=%.1f most=%.0f never=%d delay_ms=%.1f most=%.0f\n",
                fg_line_drawn_now() ? "drawn" : "given", s, had.real / s, (had.real + had.made - had.out) / s,
                had.per[0], had.per[1], had.per[2], had.made, had.out, had.given, had.drawn, had.unborn,
                had.texture / had.real, had.texture_most, had.drawable / had.real, had.drawable_most,
                had.gap[0], had.gap[1], had.gap[2], had.gap[3], had.gap[4], had.gap[5], had.gap[6], had.gap[7], had.gap[8],
                had.gaps ? had.gap_sum / had.gaps * 1e3 : 0, had.gap_most * 1e3, had.never,
                had.timed ? had.delay / had.timed : 0, had.delay_most);
    static int turns;       // this thread's
    const int mode = fg_line_drawn_mode();
    if (mode > 1) atomic_store(&fg_line_turn, mode > 2 && (turns += had.made > 40) >= mode ? 1 : !atomic_load(&fg_line_turn));
}

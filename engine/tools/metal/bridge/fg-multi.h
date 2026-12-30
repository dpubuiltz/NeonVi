// 3x and 4x frame generation (WINMAC_FG_MULTIPLIER): the projection of tools/metal/fg-projection makes two or three
// frames between two real ones. Included by tools/macos/metal-bridge.sh ahead of present(); the Metal 4 present
// (mtl4-fx.h) shares fg_multi_begin and fg_multi_end. Guarded by `submit_lock`.

#include "silvex-live.h"
enum { FG_MULTI_MAX = 9 };

// Seconds between two refreshes of the screen; 60 a second where macOS does not say.
static double fg_refresh(void)
{
    static dispatch_once_t once;
    static double dt = 1.0 / 60.0;
    dispatch_once(&once, ^{
        CGDisplayModeRef mode = CGDisplayCopyDisplayMode(CGMainDisplayID());
        double hz = mode ? CGDisplayModeGetRefreshRate(mode) : 0;
        if (mode) CGDisplayModeRelease(mode);
        if (hz >= 24 && hz <= 480) dt = 1.0 / hz;
    });
    return dt;
}

// `WINMAC_FG_TARGET=40` (off unless set; 24 to 120), with filling: so many frames shown a second, whatever is rendered, in
// place of one for each refresh. 13 rendered are then about 3x, 10 are 4x and 8 are 5x. It costs a third less than 60.
static int fg_target(void)
{
    static dispatch_once_t once;
    static int target;
    dispatch_once(&once, ^{
        const char *e = getenv("WINMAC_FG_TARGET");
        int n = e ? atoi(e) : 0;
        target = n >= 24 && n <= 120 ? n : 0;
    });
    return target;
}

// `WINMAC_METALFX_FG_FILL=1` (off unless set), with 4x on Metal 4 and WINMAC_METALFX_FG_LINE=1: as many made frames as
// the screen has refreshes for, 1 to 9, in place of three. A warm MacBook Air renders 10 to 13 frames a second, and 4x
// then shows 40 to 52 on a screen of 60. Not on faster screens, where it would make twice as many (not measured).
static BOOL fg_ahead_on(void);
static BOOL fg_ahead_exact(void);
static BOOL fg_fill_on(void)
{
    static dispatch_once_t once;
    static BOOL on;
    dispatch_once(&once, ^{
        const char *fill = getenv("WINMAC_METALFX_FG_FILL"), *line = getenv("WINMAC_METALFX_FG_LINE");
        on = fill && !strcmp(fill, "1") && line && !strcmp(line, "1") && (fg_refresh() > 1.0 / 76.0 || fg_target() > 0);
    });
    return fg_ahead_exact() || (on && (fg_multiplier == 4 || (fg_multiplier == 3 && fg_target() > 0)));
}

// 2x with its frame ahead of the real one asked for, where that works: Metal 4, and the thread of fg-line.h.
static BOOL fg_two_ahead(void)
{
    static dispatch_once_t once;
    static BOOL asked;
    dispatch_once(&once, ^{
        const char *ahead = getenv("WINMAC_FG_AHEAD"), *line = getenv("WINMAC_METALFX_FG_LINE");
        asked = ahead && !strcmp(ahead, "1") && line && !strcmp(line, "1");
    });
    return asked && mtl4_cmd_active() && mtl4_fx_enabled();
}
static BOOL fg_many(void) { return fg_multiplier > 2 || (fg_two_ahead() && fg_project_pso && !fg_project_failed); }
// 2x and 3x with their frames ahead of the real one: that many for each and no more, unlike 4x, which fills the screen.
static BOOL fg_ahead_exact(void) { return fg_multiplier < 4 && !fg_target() && fg_two_ahead() && fg_many() && fg_ahead_on(); }

// Seconds from one shown frame to the next that filling aims at.
static double fg_every(void)
{
    double refresh = fg_refresh();
    return fg_target() > 0 && 1.0 / fg_target() > refresh ? 1.0 / fg_target() : refresh;
}

// Frames to show, the real one among them, for a real frame of `frame` seconds. What is left over or too much goes to
// the next one, so that over time each refresh has its picture and no more are made than are shown. `waiting`: pictures
// of the frame before that still wait for the screen. None: the frame came late, so one more is made, which covers the
// next that does; more than two: one less.
static _Atomic int fg_line_left;    // frames given to the thread of fg-line.h and not taken up by it
static int fg_fill_last;            // what it said last, for tools/macos/tests/fg-multi.sh
static int fg_fill_count(double frame, double refresh, int waiting, double *left)
{
    double want = frame / refresh + *left + (waiting < 1 ? 1 : waiting > 2 ? -1 : 0);
    int total = (int)lrint(want);
    int fits = total < 2 ? 2 : total > FG_MULTI_MAX + 1 ? FG_MULTI_MAX + 1 : total;
    *left = fits == total ? want - total : 0;
    fg_fill_last = fits;
    return fits;
}
static double fg_fill_left; // guarded by submit_lock

// WINMAC_FG_TARGET keeps a beat. The count above aims at a picture for each refresh and makes one more whenever none waits:
// with a target of 40 that showed 52 a second on a cool MacBook Air and 40 on a warm one. Here a frame gets the pictures that
// the time it really took is worth, what is over goes to the next, and each stays its even share of refreshes, 1 and 2 in
// turn for 40 on a screen of 60. A long frame's pictures play at their own speed after it and not squeezed together.
struct fg_beat { double left, phase; int hold; };
static struct fg_beat fg_beat_now;      // guarded by submit_lock
static int fg_beat_count(struct fg_beat *b, double took, double every, int waiting)
{
    double want = (took > 0.25 ? 0.25 : took) / every + b->left;
    int total = (int)lrint(want), fits = total < 2 ? 2 : total > FG_MULTI_MAX + 1 ? FG_MULTI_MAX + 1 : total;
    // Two at the least: what that is too much is taken off the next ones, so that a faster game does not raise the beat.
    b->left = fits == total ? want - total : fits > total ? fmax(want - fits, -1) : 0;
    if (waiting > 2 && fits > 2) fits--;     // the game got faster: what waits is shown first, one fewer is made
    fg_fill_last = fits;
    return fits;
}
// `n` made frames and the real one after them.
static double fg_multi_last_at[FG_MULTI_MAX];   // for tools/macos/tests/fg-multi.sh
static void fg_beat_share(struct fg_beat *b, double every, double refresh, int n, double *after, double *at)
{
    int before = b->hold > 0 ? b->hold : 1, sum = before, hold = before;
    int shown[FG_MULTI_MAX];
    for (int i = 0; i <= n; i++) {
        after[i] = (hold - 0.3) * refresh;              // how long the picture before this one stays, at the least
        b->phase += every / refresh;
        hold = (int)floor(b->phase + 1e-9);
        if (hold < 1) hold = 1;
        b->phase -= hold;
        if (i < n) { shown[i] = sum; sum += hold; }
    }
    for (int i = 0; i < n; i++) fg_multi_last_at[i] = at[i] = (double)shown[i] / sum;
    b->hold = hold;
}

// What one real frame's made frames are made of.
struct fg_multi {
    int n;                                  // frames to make; 0: none this time
    id<MTLTexture> cur, prev, out[FG_MULTI_MAX];
    id<MTLTexture> seed;                    // this frame starts a history: kept here for the next
    float mv_sx, mv_sy, fov;
    BOOL ahead;                             // fg-ahead.h: `at` is how far after the real frame, which is shown first
    BOOL reset, hold;                       // hold: a slow frame, shown without waiting
    double at[FG_MULTI_MAX];                // the moment each made frame shows, 0 the frame before, 1 this one
    double after[FG_MULTI_MAX + 1];         // the least seconds before each made frame, and last the real one
    NSMutableArray *retain;
};

// The Metal 4 present shows its frames on a queue of their own, so each needs a texture of its own.
static id<MTLTexture> fg_multi_tex[FG_MULTI_MAX - 1];
static u64 fg_multi_w[FG_MULTI_MAX - 1], fg_multi_h[FG_MULTI_MAX - 1];
static u64 fg_multi_fmt[FG_MULTI_MAX - 1], fg_multi_usage[FG_MULTI_MAX - 1];

static void fg_multi_release(void)
{
    for (int i = 0; i < FG_MULTI_MAX - 1; i++) {
        if (fg_multi_tex[i]) defer_unresident(fg_multi_tex[i]);
        fg_multi_tex[i] = nil;
    }
}

// Shares a real frame's time, in whole refreshes of the screen, among the `n` made frames and the real one.
// A hold a little over one refresh lasts two. With the frame's time divided by the frames shown, 4x at 15 frames a
// second (16.7 ms each) so took 1 + 2 + 2 + 2 = 7 refreshes in place of 4, 3x 5 in place of 4 or 3: the drawables ran
// out, the title waited in nextDrawable, its frames took longer, and the holds with them, for good (8.57 frames a second
// at 35 ms of GPU work). The holds here come to less than the frame took, so a title that can go faster does.
//
// `at`: a picture shows the moment it will be on screen. Made at equal steps but shown for one refresh here and two there,
// as 3x at 12 frames a second is, even motion looks uneven.
static void fg_multi_share(double frame, double refresh, int n, double *after, double *at)
{
    int total = (int)lrint(frame / refresh);
    if (total < 1) total = 1;
    after[0] = 0;
    for (int i = 1; i <= n; i++) {
        int hold = i * total / (n + 1) - (i - 1) * total / (n + 1);
        // Less than the whole refreshes, so that a time a little late does not wait for one more.
        after[i] = hold > 1 ? (hold - 0.3) * refresh : hold ? 0.7 * refresh : 0;
    }
    const int own = total - n * total / (n + 1);    // refreshes the frame before stays
    for (int i = 0; i < n; i++)
        fg_multi_last_at[i] = at[i] = total > n ? (double)(own + i * total / (n + 1)) / total : (double)(i + 1) / (n + 1);
}

static int fg_ahead_count(double usual, double took, double every, double *at);
static int fg_ahead_steps(double usual, double took, double refresh, int mult, double *at, double *due);
static double fg_ahead_due[FG_MULTI_MAX + 1];  // of 2x and 3x: seconds after the real frame, by turn; guarded by submit_lock
static BOOL fg_line_setup(MTLPixelFormat format);

// Fills `m`. `can_show`: no drawable is held yet, so the made frames can go ahead of the real one.
// `own_out`: a texture for each made frame, not one for all.
static void fg_multi_begin(struct fg_multi *m, id<MTLTexture> src, BOOL split, NSUInteger in_w, NSUInteger in_h,
                           BOOL can_show, BOOL own_out)
{
    NSUInteger out_w = src.width, out_h = src.height;
    MTLTextureUsage col_u = MTLTextureUsageShaderRead;
    MTLTextureUsage out_u = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget | MTLTextureUsageShaderWrite;
    if (!fg_project_compile(device) || !fg_project_size(in_w, in_h, out_w, out_h)
        || !fg_project_color_format(src.pixelFormat) // RGBA8, and the title's HDR10 picture (hdr.h)
        || !fg_project_match(src, src.pixelFormat, out_w, out_h, MTLTextureUsageShaderRead)) {
        fg_idle(7, "the snapshot or source texture is not one 3x and 4x can project");
        return;
    }
    u64 now = now_ns();
    const BOOL fill = own_out && fg_fill_on();
    // A frame this slow is a scene or a load that starts anew. On a warm Mac one in six ordinary frames takes more than
    // 180 ms, and each left the screen without its eight pictures; a real cut says so itself (fg_snap_reset).
    const u64 slow = fill ? 320000000ull : 180000000ull;
    // Nothing is predicted over a cut. Between two frames the projection sees to that itself.
    BOOL cut = (fill && fg_ahead_on() && fg_snap_reset) || fg_snap_dt > (float)slow * 1e-9f || (fg_prev_time_ns && now - fg_prev_time_ns > slow);
    BOOL matches = atomic_load_explicit(&fg_prev_ready, memory_order_acquire)
        && fg_prev_split == split && !cut && fg_prev_color
        && fg_prev_w == (u64)out_w && fg_prev_h == (u64)out_h
        && fg_prev_fmt == (u64)src.pixelFormat && (fg_prev_usage & (u64)col_u) == (u64)col_u;
    fg_prev_split = split;
    if (!matches || !can_show) {
        fg_project_ready = fg_was_projected = NO;
        m->seed = mfx_ensure_private_tex(&fg_prev_color, &fg_prev_w, &fg_prev_h, &fg_prev_fmt, &fg_prev_usage,
                                         out_w, out_h, src.pixelFormat, col_u, nil);
        if (m->seed) fg_prev_time_ns = now;
        else fg_idle(9, "no texture for the frame before");
        atomic_store_explicit(&fg_prev_ready, m->seed != nil, memory_order_release);
        fg_need_reset = 1;
        return;
    }
    double elapsed = (fg_prev_time_ns > 0 && now > fg_prev_time_ns) ? (double)(now - fg_prev_time_ns) * 1e-9 : 1.0 / 30.0;
    double ema = fg_ema_dt > 0.0 ? fg_ema_dt : 1.0 / 30.0;
    fg_prev_time_ns = now;
    const double longest = fill ? 0.170 : 0.125;
    if (elapsed > 0.25 && !fill) {
        fg_need_reset = 1;
        fg_ema_dt = 1.0 / 30.0;
    } else {
        fg_ema_dt = 0.85 * fg_ema_dt + 0.15 * (elapsed < 0.008 ? 0.008 : elapsed > longest ? longest : elapsed);
    }
    int hitch = fg_hitch_skip_on();
    if (hitch && !fill && elapsed > ema * 2.0 && elapsed > 0.080) {
        m->seed = fg_prev_color;
        fg_need_reset = 1;
        return;
    }
    const BOOL beat = fill && fg_target() > 0;
    m->ahead = fill && fg_ahead_on() && fg_line_setup(layer.pixelFormat);
    int n = m->ahead && fg_ahead_exact() ? fg_ahead_steps(fg_ema_dt, elapsed, fg_refresh(), fg_multiplier, m->at, fg_ahead_due)
        : m->ahead ? fg_ahead_count(fg_ema_dt, elapsed, fg_every(), m->at) : beat ? fg_beat_count(&fg_beat_now, elapsed, fg_every(), atomic_load(&fg_line_left)) - 1
        : fill ? fg_fill_count(fg_ema_dt, fg_every(), atomic_load(&fg_line_left), &fg_fill_left) - 1 : fg_multiplier - 1;
    // The launcher can ask for fewer on a hot Mac. They then share the whole frame's time, as 3x and 4x do.
    silvex_live_watch();
    const int most = fill ? atomic_load(&silvex_live_made) : 0;
    const BOOL fewer = most && n > most - 1;
    if (fewer) { n = most - 1; fg_fill_left = 0; fg_fill_last = most; }
    if (n > FG_MULTI_MAX) n = FG_MULTI_MAX;
    m->retain = [NSMutableArray new];
    m->cur = mfx_ensure_private_tex(&fg_curr_color, &fg_curr_w, &fg_curr_h, &fg_curr_fmt, &fg_curr_usage,
                                    out_w, out_h, src.pixelFormat, col_u, m->retain);
    m->out[0] = mfx_ensure_private_tex(&fg_interp_out, &fg_out_w, &fg_out_h, &fg_out_fmt, &fg_out_usage,
                                       out_w, out_h, src.pixelFormat, out_u, m->retain);
    BOOL made = m->cur && m->out[0];
    for (int i = 1; i < n; i++) {
        m->out[i] = !own_out ? m->out[0]
            : mfx_ensure_private_tex(&fg_multi_tex[i - 1], &fg_multi_w[i - 1], &fg_multi_h[i - 1],
                                     &fg_multi_fmt[i - 1], &fg_multi_usage[i - 1],
                                     out_w, out_h, src.pixelFormat, out_u, m->retain);
        if (!m->out[i]) made = NO;
    }
    if (!made) {
        fg_idle(10, "no texture for the frames 3x and 4x make");
        return;
    }
    os_unfair_lock_lock(&residency_lock);
    drain_pending_residency();
    if (residency_dirty) { pace_residency(residency); if (keep_ms() || detach_on()) keep_resident(); residency_dirty = 0; }
    os_unfair_lock_unlock(&residency_lock);
    m->prev = fg_prev_color;
    m->mv_sx = fg_mv_scale_custom ? fg_mv_sx : fg_snap_mv_sx;
    m->mv_sy = fg_mv_scale_custom ? fg_mv_sy : fg_snap_mv_sy;
    m->fov = (fg_clean() && isfinite(fg_snap_fov) && fg_snap_fov > 0.0f && fg_snap_fov < 180.0f) ? fg_snap_fov : 60.0f;
    m->reset = fg_need_reset || fg_snap_reset;
    m->hold = hitch && !fill && elapsed > ema * 1.35 && elapsed > 0.050;
    if (m->ahead) fg_fill_last = n + 1;
    else if (beat && !fewer) fg_beat_share(&fg_beat_now, fg_every(), fg_refresh(), n, m->after, m->at);
    else fg_multi_share(fill && !fewer && !beat ? (n + 1) * fg_refresh() : fg_ema_dt, fg_refresh(), n, m->after, m->at);
    if (m->hold) for (int i = 0; i < n; i++) m->at[i] = (double)(i + 1) / (n + 1); // shown one right after the other
    m->n = n;
}

// After at least one frame was made: this frame's picture becomes the one before the next.
static void fg_multi_end(const struct fg_multi *m, NSUInteger in_w, NSUInteger in_h, const char *path)
{
    if (++fg_interp_count == 1)
        fprintf(stderr, "winmac_metal: Projected %dx Frame Generation active (%s, world=%lux%lu, mv/depth=%lux%lu, "
                "mv_scale=%.2f,%.2f, fov=%.1f)\n", m->n + 1, path, (unsigned long)m->cur.width,
                (unsigned long)m->cur.height, (unsigned long)in_w, (unsigned long)in_h, m->mv_sx, m->mv_sy, m->fov);
    fg_was_projected = YES;
    fg_need_reset = 0;
    id<MTLTexture> t = fg_prev_color; fg_prev_color = fg_curr_color; fg_curr_color = t;
    u64 u;
    u = fg_prev_w; fg_prev_w = fg_curr_w; fg_curr_w = u;
    u = fg_prev_h; fg_prev_h = fg_curr_h; fg_curr_h = u;
    u = fg_prev_fmt; fg_prev_fmt = fg_curr_fmt; fg_curr_fmt = u;
    u = fg_prev_usage; fg_prev_usage = fg_curr_usage; fg_curr_usage = u;
}

// still-text.h
static BOOL still_text_ready(const struct fg_multi *m);
static void still_text_m3(id<MTLCommandBuffer> cb, const struct fg_multi *m, id<MTLTexture> mv, int from, int count, BOOL mask);

// The Metal 3 present's: makes and shows the frames of `m`. NO: none was shown.
static BOOL fg_multi_m3(const struct fg_multi *m, const struct present_args *a, id<MTLTexture> src,
                        id<MTLRenderPipelineState> pipeline, int filter, BOOL fit, BOOL split,
                        NSUInteger in_w, NSUInteger in_h, BOOL paced)
{
    int shown = 0, mult = m->n + 1;
    u64 frame = a->frame;
    NSMutableArray *retain = m->retain;
    const BOOL keep_text = !split && still_text_ready(m);
    for (int sub = 1; sub <= m->n; ++sub) {
        id<CAMetalDrawable> drawable = [layer nextDrawable];
        if (!drawable) { fg_idle(11, "no drawable for a made frame"); break; }
        id<MTLCommandBuffer> cb = [queue commandBuffer];
        if (sub == 1) {
            mtl4_sync_to_m3(cb);
            if (!split) {
                id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
                [blit waitForFence:fence];
                [blit copyFromTexture:src sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 0, 0)
                           sourceSize:MTLSizeMake(src.width, src.height, 1)
                            toTexture:m->cur destinationSlice:0 destinationLevel:0 destinationOrigin:MTLOriginMake(0, 0, 0)];
                [blit updateFence:fence];
                [blit endEncoding];
            }
        }
        if (!fg_project_encode_at(cb, fence, m->cur, m->prev, src, m->out[sub - 1], fg_depth_r32f, fg_motion_snap,
                                  m->mv_sx, m->mv_sy, m->fov, fg_snap_depth_rev != 0, m->reset,
                                  (float)m->at[sub - 1], sub == 1, sub == m->n)) {
            fg_idle(12, "the projection of 3x and 4x could not be encoded");
            break;
        }
        if (keep_text) still_text_m3(cb, m, fg_motion_snap, sub - 1, 1, sub == 1);
        fg_encode_interp_pass(cb, drawable, m->out[sub - 1], m->cur, src, a->overlay, pipeline, filter, fit, split,
                              !m->reset, NO, NO, m->mv_sx, m->mv_sy, NULL);
        [cb addCompletedHandler:^(id<MTLCommandBuffer> done) {
            (void)retain;
            if (done.status == MTLCommandBufferStatusError) {
                if (error_word) atomic_fetch_add(error_word, 1);
                static _Atomic u64 said;
                if (atomic_fetch_add(&said, 1) < 4)
                    fprintf(stderr, "winmac_metal: fg %dx command buffer failed: code %ld, %s\n", mult,
                            (long)done.error.code, done.error.localizedDescription.UTF8String ?: "?");
            } else if (gpu_word && done.GPUEndTime > done.GPUStartTime && done.GPUEndTime - done.GPUStartTime < 60.0) {
                u64 ns = (u64)((done.GPUEndTime - done.GPUStartTime) * 1e9);
                if (paced) fprintf(stderr, "pace32 interp frame=%llu sub=%d/%d gpu_ns=%llu\n", frame, sub, mult, ns);
                atomic_fetch_add(gpu_word, ns);
            }
        }];
        if (paced) pace_display(drawable, frame, 1);
        if (m->hold || m->after[sub - 1] <= 0) [cb presentDrawable:drawable];
        else [cb presentDrawable:drawable afterMinimumDuration:m->after[sub - 1]];
        commit_timed(cb);
        fg_note_shown();
        shown++;
    }
    if (!shown) return NO;
    fg_multi_end(m, in_w, in_h, "Metal 3");
    return YES;
}

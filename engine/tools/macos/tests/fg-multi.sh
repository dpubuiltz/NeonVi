#!/bin/sh
# Runs the bridge's own present() at 2x, 3x and 4x frame generation (WINMAC_FG_MULTIPLIER) on the Metal 3 and, on
# macOS 26 or newer, the Metal 4 path, into a layer without a window. A bar moves 24 pixels a frame. Checks that each
# real frame takes as many drawables as the multiplier says, that every made frame of 3x and 4x has the bar where its
# time puts it, that a change of the multiplier while running works, and that the GPU reports no error. No game.
set -eu
root="$(cd "$(dirname "$0")/../../.." && pwd)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/winmac-fg-multi.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
sh "$root/tools/macos/metal-bridge.sh" "$tmp/out" none >/dev/null
sed -n '/^#import <AppKit\/AppKit.h>/,/^OBJC$/p' "$root/tools/macos/metal-bridge.sh" | sed '$d' > "$tmp/check.m"
cat >> "$tmp/check.m" <<'OBJC'
#define CHECK(x) do { if (!(x)) { fprintf(stderr, "fg-multi: line %d: %s\n", __LINE__, #x); exit(1); } } while (0)
static int taken;
static BOOL ten; // TEST_HDR: the title's HDR10 picture, 10 bits a channel
static uint32_t in_ten(uint32_t c) { uint32_t v = 3u << 30; for (int i = 0; i < 3; i++) v |= ((c >> 8 * i & 255) * 1023 / 255) << 10 * i; return v; }
// Blocks of 6 x 8 pixels without a pattern that repeats: one that does looks the same after a whole number of steps, and
// then nothing can tell standing still from moving.
static int letter(int x, int y) { unsigned n = (unsigned)(x / 6) * 73856093u ^ (unsigned)(y / 8) * 19349663u; n ^= n >> 13; n *= 1274126177u; return n >> 16 & 1; }
@interface CountingLayer : CAMetalLayer
@end
@implementation CountingLayer
- (id<CAMetalDrawable>)nextDrawable { taken++; return [super nextDrawable]; }
@end

enum { W = 2560, H = 1440, IW = 1280, IH = 720, STEP = 24, FRAMES = 24 };
static id<MTLTexture> frames[FRAMES];

static id<MTLTexture> shared(MTLPixelFormat f, NSUInteger w, NSUInteger h, const void *px, NSUInteger row)
{
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:w height:h mipmapped:NO];
    d.storageMode = MTLStorageModeShared;
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    id<MTLTexture> t = [device newTextureWithDescriptor:d];
    CHECK(t);
    [t replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:px bytesPerRow:row];
    make_resident(t);
    return t;
}

// The middle of the bar in a made frame.
static double bar(id<MTLTexture> t)
{
    CHECK(t);
    static id<MTLBuffer> b;
    if (!b) b = [device newBufferWithLength:W * 4 options:MTLResourceStorageModeShared];
    id<MTLCommandQueue> q = [device newCommandQueue];
    id<MTLCommandBuffer> cb = [q commandBuffer];
    id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, H / 2, 0)
            sourceSize:MTLSizeMake(W, 1, 1) toBuffer:b destinationOffset:0 destinationBytesPerRow:W * 4 destinationBytesPerImage:W * 4];
    [e endEncoding];
    [cb commit];
    [cb waitUntilCompleted];
    const uint8_t *p = b.contents;
    double sum = 0, n = 0;
    for (int x = 0; x < W; x++) if (ten ? (((const uint32_t *)p)[x] & 1023) > 512 : p[4 * x] > 128) { sum += x; n++; }
    CHECK(n > 40 && n < 90);
    return sum / n;
}

// How many of the letters' pixels a made frame has wrong, of 38400.
static int torn(id<MTLTexture> t)
{
    static id<MTLBuffer> b;
    if (!b) b = [device newBufferWithLength:W * 4 * 32 options:MTLResourceStorageModeShared];
    id<MTLCommandBuffer> cb = [[device newCommandQueue] commandBuffer];
    id<MTLBlitCommandEncoder> e = [cb blitCommandEncoder];
    [e copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0, 200, 0)
            sourceSize:MTLSizeMake(W, 32, 1) toBuffer:b destinationOffset:0 destinationBytesPerRow:W * 4 destinationBytesPerImage:W * 4 * 32];
    [e endEncoding]; [cb commit]; [cb waitUntilCompleted];
    const uint32_t *p = b.contents;
    int n = 0;
    for (int y = 0; y < 32; y++) for (int x = 600; x < 1800; x++) {
        const uint32_t want = letter(x, y + 200) ? 0x00ffffu : 0u;
        n += (p[y * W + x] & (ten ? 0x3fffffffu : 0xffffffu)) != (ten ? in_ten(want) & 0x3fffffffu : want);
    }
    return n;
}

// TEST_UPSCALE: the picture shown is what the title's upscale makes in the title's own command buffer, right before the
// present, and depth and motion come from there too. So made frames are made from the upscaled picture.
static id<MTLTexture> small[FRAMES], small_depth, small_motion;
static uint32_t bits(float f) { uint32_t u; memcpy(&u, &f, 4); return u; }
static void upscale_inputs(const float *z, const _Float16 *mv)
{
    _Float16 *px = malloc(IW * IH * 8);
    for (int i = 0; i < FRAMES; i++) {
        for (int y = 0; y < IH; y++) for (int x = 0; x < IW; x++) {
            _Float16 *c = px + 4 * (y * IW + x);
            c[0] = c[1] = c[2] = abs(2 * x - (1000 + i * STEP)) <= 32 ? 1.0f : 0.125f; c[3] = 1;
        }
        small[i] = shared(MTLPixelFormatRGBA16Float, IW, IH, px, IW * 8);
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm width:W height:H mipmapped:NO];
        d.storageMode = MTLStorageModePrivate;
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite | MTLTextureUsageRenderTarget;
        frames[i] = [device newTextureWithDescriptor:d];
        CHECK(frames[i]);
        make_resident(frames[i]);
    }
    small_depth = shared(MTLPixelFormatR32Float, IW, IH, z, IW * 4);
    small_motion = shared(MTLPixelFormatRG16Float, IW, IH, mv, IW * 4);
    // Made in the background; MetalFX upscales until then.
    for (int i = 0; i < 200 && up_mode() != UP_METALFX && !up_ready(); i++) usleep(100000);
    CHECK(up_mode() == UP_METALFX || up_ready());
}
static void upscale(int i)
{
#define T_OF(t) (u64)(uintptr_t)(__bridge void *)(t)
    u64 s[] = { 28ull | 16ull << 16, T_OF(small[i]), T_OF(small_depth), T_OF(small_motion), 0, 0, T_OF(frames[i]),
        IW | (u64)IH << 32, W | (u64)H << 32, IW | (u64)IH << 32, 0, bits(1) | (u64)bits(1) << 32, bits(1), 0x8ull | (i == 0 ? 1ull << 16 : 0),
        bits(0.1f) | (u64)bits(1000) << 32, bits(60) | (u64)bits(1.0f / 30) << 32 };
    struct submit_args a = { .stream = (u64)(uintptr_t)s, .words = sizeof s / 8 };
    submit(&a);
    if (!a.ok) fprintf(stderr, "fg-multi: upscale refused at %llu\n", (unsigned long long)a.bad);
    CHECK(a.ok);
}

static int show(int i, _Atomic u64 *errors)
{
    if (small[0]) goto shown;
    pthread_mutex_lock(&submit_lock);
    fg_snap_w = IW; fg_snap_h = IH;
    fg_snap_mv_sx = fg_snap_mv_sy = 1.0f;
    fg_snap_dt = 1.0f / 30; fg_snap_fov = 60; fg_snap_depth_rev = 1; fg_snap_reset = 0;
    pthread_mutex_unlock(&submit_lock);
    atomic_store(&fg_snap_valid, 1);
shown:;
    struct present_args a = { .frame = i + 1, .texture = (u64)(uintptr_t)(__bridge void *)frames[i], .width = W, .height = H, .pq = ten };
    int before = taken;
    present(&a);
    CHECK(a.ok && a.width && a.height);
    usleep(33000);
    CHECK(!atomic_load(errors));
    return taken - before;
}

// Each picture is on screen for whole refreshes: a frame's holds must leave it room to get faster, whatever it took.
static void check_share(void)
{
    double steps[FG_MULTI_MAX + 1], at[FG_MULTI_MAX];
    // Even motion on screen: a picture that stays two refreshes is followed by twice the step.
    for (int n = 1; n <= FG_MULTI_MAX; n++) for (int total = 1; total <= 30; total++) {
        fg_multi_share(total / 60.0, 1.0 / 60.0, n, steps, at);
        double shown = 1;
        for (int i = n - 1; i >= 0; i--) {
            CHECK(at[i] > 0 && at[i] < 1);
            int hold = steps[i + 1] > 1.0 / 60.0 ? (int)ceil(steps[i + 1] * 60.0) : steps[i + 1] > 0;
            if (total > n) { CHECK(fabs((shown - at[i]) * total - hold) < 1e-6); }
            else CHECK(shown > at[i]);
            shown = at[i];
        }
    }
    CHECK(fg_target() == (getenv("WINMAC_FG_TARGET") ? atoi(getenv("WINMAC_FG_TARGET")) : 0));
    if (fg_target()) { // 40 a second from whatever is rendered, each an even share of refreshes
        for (double fps = 7; fps <= 20; fps += 0.41) {
            struct fg_beat b = {0};
            int shown = 0, one = 0, two = 0; double time = 0;
            for (int i = 0; i < 600; i++) {
                double took = (i % 3 == 0 ? 1.2 : 0.9) / fps;
                int n = fg_beat_count(&b, took, fg_every(), 1) - 1;
                fg_beat_share(&b, fg_every(), 1 / 60.0, n, steps, at);
                double was = 0;
                for (int k = 0; k < n; k++) { CHECK(at[k] > was && at[k] < 1); was = at[k]; }
                for (int k = 0; k <= n; k++) { int hold = steps[k] > 1 / 60.0 ? 2 : 1; CHECK(steps[k] < 2 / 60.0); one += hold == 1; two += hold == 2; }
                shown += n + 1; time += took;
            }
            CHECK(fabs(shown / time - 40) < 0.5 && abs(one - two) <= 2);
        }
        puts("fg-multi: 40 shown a second from 7 to 20 rendered ones");
    }
    for (int n = 2; n <= 3; n++) {
        for (int start = 1; start <= 20; start++) {
            int took = start;
            for (int frame = 0; frame < 40; frame++) {
                double after[FG_MULTI_MAX + 1];
                fg_multi_share(took / 60.0, 1.0 / 60.0, n, after, at);
                CHECK(after[0] == 0);
                int next = 1;
                for (int i = 1; i <= n; i++) next += after[i] > 1.0 / 60.0 ? (int)ceil(after[i] * 60.0) : 1;
                CHECK(next <= took || next == n + 1);
                took = next;
            }
            CHECK(took == n + 1); // 3x: 20 a second, 4x: 15 a second, on 60 Hz
        }
        double after[FG_MULTI_MAX + 1];
        fg_multi_share(1.02 / 15.0, 1.0 / 60.0, n, after, at); // a little late is not a refresh more
        double sum = 0;
        for (int i = 1; i <= n; i++) sum += ceil(after[i] * 60.0);
        CHECK(sum <= 3);
    }
}

// WINMAC_METALFX_FG_FILL: over time a picture for each refresh, whatever a frame takes.
static void check_fill(void)
{
    for (double fps = 8; fps <= 30; fps += 0.37) {
        double left = 0;
        int shown = 0;
        for (int i = 0; i < 600; i++) {
            int n = fg_fill_count(1 / fps, 1 / 60.0, 1, &left);
            CHECK(n >= 2 && n <= FG_MULTI_MAX + 1 && fabs(n - 60 / fps) <= 1);
            shown += n;
        }
        CHECK(fabs(shown - 600 * 60 / fps) <= 1);
    }
    double left = 0;
    CHECK(fg_fill_count(1 / 12.0, 1 / 60.0, 0, &left) == 6 && fg_fill_count(1 / 12.0, 1 / 60.0, 3, &left) == 4);
    left = 0;
    CHECK(fg_fill_count(1 / 4.0, 1 / 60.0, 1, &left) == FG_MULTI_MAX + 1 && left == 0);
    CHECK(fg_fill_count(1 / 60.0, 1 / 60.0, 1, &left) == 2 && left == 0);
    for (int i = 0; i < 100; i++) CHECK(fg_fill_count((i % 2 ? 0.98 : 1.02) / 15.0, 1 / 60.0, 1, &left) == 4); // 15 stays 4x
}

// 2x and 3x ahead of the real frame: each at a refresh of its own, evenly, and none that the screen has no refresh for.
static void check_steps(void)
{
    double at[FG_MULTI_MAX], due[FG_MULTI_MAX + 1];
    for (int mult = 2; mult <= 3; mult++) for (int hz = 60; hz <= 120; hz += 60) for (double fps = 7; fps <= hz; fps += 0.37) {
        const double usual = 1 / fps, r = 1.0 / hz;
        int n = fg_ahead_steps(usual, usual, r, mult, at, due);
        CHECK(n >= 1 && n < mult);
        double was = 0;
        for (int i = 0; i < n; i++) {
            CHECK(due[i + 1] >= was + r * 0.99 && fabs(at[i] - fmin(due[i + 1] / usual, 1.5)) < 1e-9);
            CHECK(n == 1 || due[i + 1] < usual);
            if (usual > mult * r) CHECK(fabs(due[i + 1] - (i + 1) * usual / mult) <= r / 2 + 1e-9);
            was = due[i + 1];
        }
        if (usual > mult * r * 1.01) CHECK(n == mult - 1);
    }
    CHECK(fg_ahead_steps(1 / 30.0, 1 / 30.0, 1 / 60.0, 3, at, due) == 1 && fabs(at[0] - 0.5) < 1e-6);
}

// SILVEX_LIVE: the lines the bridge reads, and nothing where there are none.
static void check_live(void)
{
    silvex_live_parse("draw=0.3\nmade=4\nnote=Warm  Saver 2\n");
    int at = atomic_load(&silvex_live_noted);
    CHECK(atomic_load(&silvex_live_made) == 4 && at && !strcmp(silvex_live_notes[at - 1], "Warm  Saver 2"));
    CHECK(present_filter_live == 0);
    present_filter_mode = 2;
    silvex_live_parse("filter=edge\n"); CHECK(present_filter() == 3);
    silvex_live_parse("filter=linear\r\n"); CHECK(present_filter() == 1);
    present_filter_mode = 1; silvex_live_parse("filter=edge\n"); CHECK(present_filter() == 1); // never a dearer one
    silvex_live_parse("filter=nonsense\n"); CHECK(!present_filter_live);
    present_filter_mode = -1;
    silvex_live_parse("made=40\nnote=\n");
    CHECK(!atomic_load(&silvex_live_made) && !atomic_load(&silvex_live_noted));
    silvex_live_parse("note=a line much longer than the counter has room for\n");
    CHECK(strlen(silvex_live_notes[atomic_load(&silvex_live_noted) - 1]) == 23);
    silvex_live_parse("");
    CHECK(!atomic_load(&silvex_live_noted));
}

int main(int argc, char **argv)
{
    check_live();
    check_share();
    check_fill();
    check_steps();
    @autoreleasepool {
        CHECK(argc == 3);
        int mult = atoi(argv[1]), metal4 = atoi(argv[2]);
        static _Atomic u64 done, errors, gpu;
        struct init_args ia = { .abi = ABI };
        ia.completion = (u64)(uintptr_t)&done; ia.errors = (u64)(uintptr_t)&errors; ia.gpu_ns = (u64)(uintptr_t)&gpu;
        init(&ia);
        CHECK(ia.ok);
        if (metal4 && !(mtl4_cmd_active() && mtl4_fx_enabled())) { puts("fg-multi: no Metal 4 here, skipped"); return 0; }
        CHECK(metal4 || !mtl4_cmd_active());
        CountingLayer *l = [CountingLayer layer];
        l.device = device; l.pixelFormat = MTLPixelFormatBGRA8Unorm;
        ten = getenv("TEST_HDR") != NULL;
        if (ten && !hdr_on()) { puts("fg-multi: no screen here shows HDR, skipped"); return 0; }
        if (ten) hdr_tag_layer(l);
        const BOOL panel_size = getenv("TEST_PANEL") != NULL; // larger than the picture, so it is scaled
        l.drawableSize = panel_size ? CGSizeMake(2940, 1654) : CGSizeMake(1280, 720); l.maximumDrawableCount = 3;
        layer = l;
        mfx_fg_init();
        CHECK(mfx_fg_enabled && fg_multiplier == mult);

        uint32_t *px = malloc(W * H * 4);
        for (int i = 0; i < FRAMES; i++) {
            for (int y = 0; y < H; y++) for (int x = 0; x < W; x++)
                px[y * W + x] = getenv("TEST_TEXT") && y >= 200 && y < 232 && x >= 600 && x < 1800 ? letter(x, y) ? 0xff00ffffu : 0xff000000u
                    : abs(x - (1000 + i * STEP)) <= 32 ? 0xffffffffu : 0xff202020u;
            if (ten) for (int k = 0; k < W * H; k++) px[k] = in_ten(px[k]);
            frames[i] = shared(ten ? MTLPixelFormatRGB10A2Unorm : MTLPixelFormatRGBA8Unorm, W, H, px, W * 4);
        }
        float *z = malloc(IW * IH * 4);
        _Float16 *mv = malloc(IW * IH * 4);
        for (int i = 0; i < IW * IH; i++) { z[i] = 0.01f; mv[2 * i] = -STEP / 2; mv[2 * i + 1] = 0; }
        fg_depth_r32f = shared(MTLPixelFormatR32Float, IW, IH, z, IW * 4);
        fg_motion_snap = shared(MTLPixelFormatRG16Float, IW, IH, mv, IW * 4);

        if (getenv("TEST_UPSCALE")) upscale_inputs(z, mv);
        if (getenv("WINMAC_FG_AHEAD") && atoi(getenv("WINMAC_FG_AHEAD")) && mult < 4) CHECK(fg_many() && fg_ahead_exact());
        const BOOL between = getenv("TEST_BETWEEN") != NULL; // 3x as it was: how late its real frames are
        if (fg_fill_on() || between) {
            // 100 ms a frame: six pictures for each, the made ones in their places.
            int full = 0, lates = 0; double late = 0;
            const BOOL ahead = !between && fg_ahead_on();
            for (int i = 0; i < 20; i++) {
                u64 before = atomic_load(&fg_line_shown);
                if (panel_size) atomic_store(&present_filter_live, i % 3 == 0 ? 0 : i % 3 == 1 ? 3 : 1); // as a hot Mac changes it
                if (small[0]) upscale(i);
                u64 handed = now_ns();
                show(i, &errors);
                usleep(60000);
                if (i >= 10) { late += (double)(atomic_load(&fg_line_real_ns) - handed) * 1e-6; lates++; }
                int n = (int)(atomic_load(&fg_line_shown) - before);
                CHECK(n <= FG_MULTI_MAX + 1);
                if (ahead) {
                    if (i < 5 || i == 9 || i == 10) continue; // after the slow frame the bar is predicted from a longer step
                } else {
                if (i == 8) { usleep(130000); continue; } // a slow frame of about 230 ms
                if (i == 9) { CHECK(between || n > 4); continue; }   // has its pictures too
                if (i < 5) continue;
                }
                const int all = between ? mult : fg_fill_last;
                if (ahead && mult < 4) CHECK(all == mult && n <= mult);
                full++;
                for (int k = 1; k < all; k++) {
                    double at = bar(k == 1 ? fg_interp_out : fg_multi_tex[k - 2]), want = 1000 + STEP * (i - !ahead + fg_multi_last_at[k - 1]);
                    if (fabs(at - want) > 2) { fprintf(stderr, "fg-multi: fill, made frame %d: bar at %.1f, not %.1f\n", k, at, want); return 1; }
                }
            }
            CHECK(full >= (ahead ? 8 : 10) && !atomic_load(&errors));
            printf("fg-multi: %dx, made frames %s: a real one goes to the screen %.0f ms after the title handed it over (100 ms a frame)\n", mult, ahead ? "ahead" : "between", late / lates);
            fflush(stdout);
            CHECK(!ahead || late / lates < 15);
            printf("fg-multi: passed (every made picture of %d frames in its place%s)\n", full, panel_size ? ", the scaling changed while running" : "");
            fflush(stdout);
            _exit(0);
        }
        int full = 0;
        for (int i = 0; i < 16; i++) {
            int n = show(i, &errors);
            CHECK(n == 1 || n == mult);
            if (n != mult || i < 4) continue;
            full++;
            if (mult == 2) continue;
            if (getenv("TEST_TEXT")) {
                int n = torn(fg_interp_out);
                if (i == 8 || (getenv("WINMAC_FG_TEXT") && n >= 384)) fprintf(i == 8 ? stdout : stderr, "fg-multi: %dx on Metal %d, letters torn: %.1f %%\n", mult, metal4 ? 4 : 3, n / 384.0), fflush(stdout);
                CHECK(getenv("WINMAC_FG_TEXT") ? n < 384 : n > 3840);
            }
            // Metal 3 makes them one after the other in one texture: the last is left. Metal 4 has one for each.
            for (int k = metal4 ? 1 : mult - 1; k < mult; k++) {
                id<MTLTexture> t = !metal4 || k == 1 ? fg_interp_out : fg_multi_tex[k - 2];
                double at = bar(t), want = 1000 + STEP * (i - 1 + fg_multi_last_at[k - 1]);
                if (fabs(at - want) > 2) {
                    fprintf(stderr, "fg-multi: %dx frame %d, made frame %d: bar at %.1f, not %.1f\n", mult, i, k, at, want);
                    return 1;
                }
            }
        }
        CHECK(full >= 8);
        // The settings menu changes it between two frames.
        for (int next = 2, i = 16; next <= 4; next++) {
            struct panel_args p = { .op = 2, .slot = 4, .value = next };
            panel(&p);
            CHECK(p.ok && p.value == (u64)next);
            int most = 0;
            for (int end = i + 2; i < end; i++) { int n = show(i, &errors); if (n > most) most = n; }
            CHECK(most == next);
            CHECK(next != 2 || !fg_multi_tex[0]);
        }
        usleep(200000);
        CHECK(!atomic_load(&errors));
        printf("fg-multi: %dx on Metal %d passed (%d of 12 frames in full)\n", mult, metal4 ? 4 : 3, full);
        fflush(stdout);
        _exit(0);
    }
}
OBJC
/usr/bin/clang -include "$tmp/out/winmac-family.h" -arch arm64 -mmacosx-version-min=15.0 -O1 -g -fobjc-arc -fvisibility=hidden \
    -Wall -Wno-unused-function -DWM_USB_AUDIO_TRIAL -framework IOKit \
    -iquote "$root/tools/metal/frame-replay" -iquote "$root/tools/metal/bridge" -I"$root/tools/metal/bridge" -I"$root" \
    "$root/tools/metal/bridge/dualsense.m" -x objective-c "$tmp/check.m" -framework CoreAudio -framework GameController \
    -framework CoreHaptics -framework Metal -framework MetalFX -framework QuartzCore -framework Foundation \
    -framework AppKit -o "$tmp/check"
part="${1:-all}"   # frames, letters, target, ahead, hdr or upscale alone
if [ "$part" = all ] || [ "$part" = frames ]; then
for metal4 in 0 1; do
    for mult in 2 3 4; do
        if ! MTL_DEBUG_LAYER="${MTL_DEBUG_LAYER:-1}" WINMAC_METAL4_CMD=$metal4 WINMAC_METALFX_FG=1 WINMAC_FG_MULTIPLIER=$mult \
            "$tmp/check" "$mult" "$metal4" 2> "$tmp/log"; then
            tail -n 25 "$tmp/log" >&2
            echo "fg-multi: ${mult}x failed (WINMAC_METAL4_CMD=$metal4)" >&2
            exit 1
        fi
        # Which present made them: Metal 4 falls back to Metal 3 without a word otherwise.
        if [ "$mult" != 2 ] && ! grep -q "Projected ${mult}x Frame Generation active (Metal $((3 + metal4))," "$tmp/log" \
            && ! grep -q 'Metal 4 is unavailable' "$tmp/log"; then
            echo "fg-multi: ${mult}x did not run on Metal $((3 + metal4))" >&2
            exit 1
        fi
    done
done
if ! MTL_DEBUG_LAYER="${MTL_DEBUG_LAYER:-1}" WINMAC_METAL4_CMD=1 WINMAC_METALFX_FG=1 WINMAC_FG_MULTIPLIER=4 WINMAC_METALFX_FG_LINE=1 \
    WINMAC_METALFX_FG_FILL=1 "$tmp/check" 4 1 2> "$tmp/log"; then
    tail -n 25 "$tmp/log" >&2
    echo "fg-multi: filling the screen failed" >&2
    exit 1
fi
if ! MTL_DEBUG_LAYER="${MTL_DEBUG_LAYER:-1}" TEST_PANEL=1 WINMAC_METAL_PRESENT_FILTER=metalfx WINMAC_METALFX_FG_GUARD=1 WINMAC_METAL4_CMD=1 \
    WINMAC_METALFX_FG=1 WINMAC_FG_MULTIPLIER=4 WINMAC_METALFX_FG_LINE=1 WINMAC_METALFX_FG_FILL=1 "$tmp/check" 4 1 2> "$tmp/log"; then
    tail -n 25 "$tmp/log" >&2
    echo "fg-multi: changing the scaling failed" >&2
    exit 1
fi
fi
if [ "$part" = all ] || [ "$part" = letters ]; then
# Letters that stand still while the world moves: torn without WINMAC_FG_TEXT, whole with it.
for metal4 in 0 1; do
    for text in "" 1; do
        if ! env ${text:+WINMAC_FG_TEXT=1} TEST_TEXT=1 MTL_DEBUG_LAYER="${MTL_DEBUG_LAYER:-1}" WINMAC_METAL4_CMD=$metal4 WINMAC_METALFX_FG=1 \
            WINMAC_FG_MULTIPLIER=4 "$tmp/check" 4 "$metal4" 2> "$tmp/log"; then
            tail -n 25 "$tmp/log" >&2
            echo "fg-multi: letters failed (Metal 4: $metal4, WINMAC_FG_TEXT: ${text:-off})" >&2
            exit 1
        fi
    done
done
fi
if [ "$part" = all ] || [ "$part" = target ]; then
    if ! WINMAC_FG_TARGET=40 WINMAC_FG_TEXT=1 MTL_DEBUG_LAYER="${MTL_DEBUG_LAYER:-1}" WINMAC_METAL4_CMD=1 WINMAC_METALFX_FG=1 WINMAC_FG_MULTIPLIER=4 \
        WINMAC_METALFX_FG_LINE=1 WINMAC_METALFX_FG_FILL=1 "$tmp/check" 4 1 2> "$tmp/log"; then
        tail -n 25 "$tmp/log" >&2
        echo "fg-multi: a set number of frames failed" >&2
        exit 1
    fi
fi
if [ "$part" = all ] || [ "$part" = ahead ]; then
    for target in 0 40; do
        if ! WINMAC_FG_AHEAD=1 WINMAC_FG_TARGET=$target WINMAC_FG_TEXT=1 MTL_DEBUG_LAYER="${MTL_DEBUG_LAYER:-1}" WINMAC_METAL4_CMD=1 WINMAC_METALFX_FG=1 \
            WINMAC_FG_MULTIPLIER=4 WINMAC_METALFX_FG_LINE=1 WINMAC_METALFX_FG_FILL=1 "$tmp/check" 4 1 2> "$tmp/log"; then
            tail -n 25 "$tmp/log" >&2
            echo "fg-multi: pictures ahead of the real frame failed (target $target)" >&2
            exit 1
        fi
        grep "made ones not needed\|go ahead" "$tmp/log" || true
    done
    # 2x and 3x: that many for each real frame. First 3x between two real ones, to compare.
    for way in 3between 2 3; do
        between=; ahead=1; case $way in *between) between=1; ahead=0 ;; esac
        if ! env ${between:+TEST_BETWEEN=1} WINMAC_FG_AHEAD=$ahead WINMAC_FG_TEXT=1 MTL_DEBUG_LAYER="${MTL_DEBUG_LAYER:-1}" WINMAC_METAL4_CMD=1 \
            WINMAC_METALFX_FG=1 WINMAC_FG_MULTIPLIER=${way%between} WINMAC_METALFX_FG_LINE=1 WINMAC_METALFX_FG_FILL=1 "$tmp/check" "${way%between}" 1 2> "$tmp/log"; then
            tail -n 25 "$tmp/log" >&2
            echo "fg-multi: pictures ahead of the real frame failed (${way}x)" >&2
            exit 1
        fi
    done
fi
# HDR10 output: the same made frames, from a 10-bit picture, fitted to what the screen shows.
if [ "$part" = all ] || [ "$part" = hdr ]; then
    for ahead in 0 1; do
        if ! TEST_HDR=1 WINMAC_HDR=1 WINMAC_HDR_CAP=1 WINMAC_HDR_TONE_MAP=1 WINMAC_FG_AHEAD=$ahead WINMAC_FG_TEXT=1 TEST_PANEL=1 \
            WINMAC_METAL_PRESENT_FILTER=edge MTL_DEBUG_LAYER="${MTL_DEBUG_LAYER:-1}" WINMAC_METAL4_CMD=1 WINMAC_METALFX_FG=1 \
            WINMAC_FG_MULTIPLIER=4 WINMAC_METALFX_FG_LINE=1 WINMAC_METALFX_FG_FILL=1 "$tmp/check" 4 1 2> "$tmp/log"; then
            tail -n 25 "$tmp/log" >&2
            echo "fg-multi: made frames of an HDR picture failed (ahead: $ahead)" >&2
            exit 1
        fi
    done
fi
# The same with the title's upscale in front of it, by each upscaler: the made frames follow the upscaled picture, and
# the real one still goes first and waits for nothing.
if [ "$part" = all ] || [ "$part" = upscale ]; then
    for way in metalfx fsr3 fsr1 bicubic bilinear fsr3+cas; do
        cas=0; case $way in *+cas) cas=1 ;; esac
        echo "fg-multi: upscaled by $way"
        if ! TEST_UPSCALE=1 SILVEX_UPSCALER="${way%+cas}" SILVEX_CAS=$cas WINMAC_FG_AHEAD=1 WINMAC_FG_TEXT=1 MTL_DEBUG_LAYER="${MTL_DEBUG_LAYER:-1}" \
            WINMAC_METAL4_CMD=1 WINMAC_METALFX_FG=1 WINMAC_FG_MULTIPLIER=4 WINMAC_METALFX_FG_LINE=1 WINMAC_METALFX_FG_FILL=1 \
            "$tmp/check" 4 1 2> "$tmp/log"; then
            tail -n 25 "$tmp/log" >&2
            echo "fg-multi: pictures ahead of the upscaled frame failed ($way)" >&2
            exit 1
        fi
        if [ "$way" != metalfx ] && ! grep -q "upscaler: .*1280x720 to 2560x1440" "$tmp/log"; then
            tail -n 25 "$tmp/log" >&2
            echo "fg-multi: $way did not upscale" >&2
            exit 1
        fi
    done
fi

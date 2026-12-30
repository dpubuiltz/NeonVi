// SPDX-License-Identifier: GPL-3.0-or-later
// `WINMAC_FG_AHEAD=1` (off unless set; Silvex's quick response), with 3x or 4x on Metal 4 and WINMAC_METALFX_FG_LINE=1: the
// frames made are not between two real ones but after the newest. A frame between can only be made once the later one is done,
// and that one then waits until the made ones were shown: at ten real frames a second 60 to 100 ms on top of everything else.
// Here a real frame goes to the screen the moment it is done. What follows is predicted from its own motion, a picture for
// each fg_every() seconds, until the next real one is done. Those left over are dropped.
//
// The price: a prediction can be wrong. Something that turns or stops goes on a little too far and is put right by the next
// real frame, and what a thing uncovers has to be guessed.
//
// Part of Silvex, not of WinMac. The shader is silvex-core's screen/between.metal; its tests/picture.m measures it.
// Included by tools/macos/metal-bridge.sh after fg-line.h.
static NSString *const FG_AHEAD_SOURCE = @R"METAL(// SPDX-License-Identifier: GPL-3.0-or-later
// A picture for any moment between two rendered frames.
//
// Motion is where a surface was one frame earlier, minus where it is, as a part of the picture. Nearness grows towards the
// camera and halves with twice the distance. `a` is the older frame, `b` the newer one, `t` the moment: 0 is a, 1 is b.
#include <metal_stdlib>
using namespace metal;

struct Moment { float t; float2 scale; uint reversed; };
constexpr sampler smooth_s(filter::linear, address::clamp_to_edge);
constexpr sampler point_s(filter::nearest, address::clamp_to_edge);

inline float near_of(float depth, uint reversed) { return max(reversed ? depth : 1 - depth, 0.0f); }
inline bool inside(float2 p) { return all(p >= 0) && all(p <= 1); }

// The motion of the nearest surface in each 8 x 8 tile.
kernel void sx_field(texture2d<float> depth [[texture(0)]], texture2d<float> motion [[texture(1)]],
                     texture2d<float, access::write> out [[texture(2)]], constant Moment &m [[buffer(0)]],
                     uint2 at [[thread_position_in_grid]])
{
    uint2 size(depth.get_width(), depth.get_height());
    float best = -1;
    uint2 where = min(at * 8, size - 1);
    for (uint y = 0; y < 8; y += 2) for (uint x = 0; x < 8; x += 2) {
        uint2 p = min(at * 8 + uint2(x + (y >> 1 & 1), y), size - 1);
        float n = near_of(depth.read(p).r, m.reversed);
        if (n > best) { best = n; where = p; }
    }
    float2 v = motion.read(where).rg * m.scale;
    out.write(float4(all(isfinite(v)) ? v : 0, best, 0), at);
}
// Where each tile will be at the asked moment. The nearest one takes the cell, so a pixel finds a fast thing that passes over it
// however far away it is in both frames. `part`: how much of its motion a tile has left to go.
struct Throw { float2 scale; float part; uint2 grid; };
kernel void sx_throw(texture2d<float> tiles [[texture(0)]], device atomic_uint *cells [[buffer(0)]], constant Throw &m [[buffer(1)]],
                     uint2 at [[thread_position_in_grid]])
{
    float4 v = tiles.read(at);
    if (v.z <= 0) return;
    int2 to = int2(floor(float2(at) + v.xy * float2(m.grid) * m.part));
    // Half floats sort like their bits.
    uint mark = (uint(as_type<ushort>(half(v.z))) << 16) | (at.y * m.grid.x + at.x);
    for (int y = 0; y <= 1; y++) for (int x = 0; x <= 1; x++) {
        int2 c = to + int2(x, y);
        if (all(c >= 0) && all(c < int2(m.grid))) atomic_fetch_max_explicit(&cells[c.y * m.grid.x + c.x], mark, memory_order_relaxed);
    }
}
kernel void sx_clear(device uint *cells [[buffer(0)]], uint at [[thread_position_in_grid]]) { cells[at] = 0; }

// What stays in its place while the world behind it moves: text, the map, the counter. Two frames are not enough to tell: a dark
// door that passes is the same black in both by chance. So a pixel has to do it in three real frames, and `was` counts them.
kernel void sx_still(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]], texture2d<float> motion [[texture(2)]],
                     texture2d<float, access::write> out [[texture(3)]], texture2d<float> was [[texture(4)]],
                     constant Moment &m [[buffer(0)]], uint2 at [[thread_position_in_grid]])
{
    int2 size(b.get_width(), b.get_height());
    float2 moved = motion.sample(point_s, (float2(at) + 0.5f) / float2(size)).rg * m.scale * float2(size);
    half3 here = abs(half3(b.read(at).rgb) - half3(a.read(at).rgb));
    bool same = max3(here.r, here.g, here.b) < 0.03h;
    // While nothing moves there is nothing to tell, so what is known stays.
    float still = same ? was.read(at).r : 0;
    if (same && dot(moved, moved) > 2) {
        // Standing still explains the 3 x 3 around it, and moving with the world does not. Dark walls and slow turns look
        // nearly the same in both frames and are no text.
        float2 to = (float2(at) + 0.5f + moved) / float2(size);
        half stays = 0, moves = 0;
        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
            uint2 p = uint2(clamp(int2(at) + int2(x, y), 0, size - 1));
            half3 c = half3(b.read(p).rgb), d = abs(c - half3(a.read(p).rgb));
            half3 e = abs(c - half3(a.sample(smooth_s, to + float2(x, y) / float2(size)).rgb));
            half own = x == 0 && y == 0 ? 3 : 1;
            stays += own * max3(d.r, d.g, d.b); moves += own * max3(e.r, e.g, e.b);
        }
        if (moves > 0.6h && moves > 3 * stays) still = min(still + 0.34f, 1.0f);
        else if (stays > moves) still = 0;
    }
    out.write(still, at);
}

// The inside of a letter can look the same under both. It counts when it stands still and such a pixel is close by.
inline bool text_at(float2 uv, texture2d<float> a, texture2d<float> b, texture2d<float> mask) {
    float2 px = 1 / float2(mask.get_width(), mask.get_height());
    float near = mask.sample(point_s, uv).r;
    for (int i = 0; i < 4; i++) near = max(near, mask.sample(point_s, uv + px * float2(i & 1 ? 2 : -2, i & 2 ? 2 : -2)).r);
    for (int i = 0; i < 4; i++) near = max(near, mask.sample(point_s, uv + px * float2(i < 2 ? (i ? 6 : -6) : 0, i < 2 ? 0 : (i == 2 ? 6 : -6))).r);
    if (near < 0.9f) return false;
    float3 d = abs(b.sample(point_s, uv).rgb - a.sample(point_s, uv).rgb);
    return max3(d.r, d.g, d.b) < 0.03f;
}

struct Side { texture2d<float> depth, motion, tiles; device const uint *cells; };
struct Hit { float2 at, move; float near, miss; };

// The surface that is at `p` at the asked moment, seen from one frame: it is at x there and moves by `part` of its motion
// until then, so x + part * motion(x) = p.
inline Hit follow(Side s, float2 p, float part, float2 move, float2 size, constant Moment &m)
{
    float2 x = p - part * move;
    for (int i = 0; i < 2; i++) {
        move = s.motion.sample(point_s, x).rg * m.scale;
        x = p - part * move;
    }
    float2 there = s.motion.sample(point_s, x).rg * m.scale;
    return { x, there, near_of(s.depth.sample(point_s, x).r, m.reversed), length((x + part * there - p) * size) };
}
inline void keep(thread Hit &best, Hit h)
{
    bool good = h.miss < 0.75f, had = best.miss < 0.75f;
    if (good != had ? good : good ? h.near > best.near : h.miss < best.miss) best = h;
}
inline Hit search(Side s, float2 p, float part, float2 size, constant Moment &m)
{
    Hit best = follow(s, p, part, s.motion.sample(point_s, p).rg * m.scale, size, m);
    float2 tile = 8 / size, seen = best.move;
    uint2 grid(s.tiles.get_width(), s.tiles.get_height()), cell = min(uint2(p * float2(grid)), grid - 1);
    // Its own cell and the two it is closest to: one that a nearer thing took may have a neighbour that is free.
    int2 side = select(int2(-1), int2(1), fract(p * float2(grid)) > 0.5f);
    float4 v[4];
    for (int i = 0; i < 3; i++) {
        uint2 c = uint2(clamp(int2(cell) + (i == 1 ? int2(side.x, 0) : i == 2 ? int2(0, side.y) : int2(0)), 0, int2(grid) - 1));
        uint mark = s.cells[c.y * grid.x + c.x] & 0xffff;
        v[i] = s.tiles.read(uint2(mark % grid.x, mark / grid.x));
    }
    v[3] = s.tiles.sample(point_s, p);
    for (int i = 0; i < 4; i++) {
        // Only what moves otherwise and is nearer can cover what is found already.
        float2 d = (v[i].xy - seen) * size;
        if (dot(d, d) < 0.25f || (best.miss < 0.75f && v[i].z <= best.near)) continue;
        keep(best, follow(s, p, part, v[i].xy, size, m));
    }
    if (best.miss >= 0.75f) {
        // Just past the edge of something: what lies around it goes on behind.
        for (int i = 0; i < 4; i++) {
            float2 o = float2(i & 1 ? tile.x : -tile.x, i & 2 ? tile.y : -tile.y) * 2;
            keep(best, follow(s, p, part, s.motion.sample(point_s, p + o).rg * m.scale, size, m));
        }
    }
    return best;
}

// The picture between its pixels, as sharp as on them. A linear reading is an average of four, and made pictures that are softer
// than the real one before them show as a pulse. Catmull-Rom in five readings, held within the pixels around so that no edge
// gets a bright or dark line, and half of it: the whole made pictures sharper than the real ones (tests/picture.m, "sharp").
inline float3 sharp_at(texture2d<float> t, float2 uv)
{
    float2 size(t.get_width(), t.get_height()), x = uv * size, c = floor(x - 0.5f) + 0.5f, f = x - c;
    if (all(abs(f - round(f)) < 0.02f)) return t.sample(smooth_s, uv).rgb;
    float2 w0 = f * (-0.5f + f * (1 - 0.5f * f)), w1 = 1 + f * f * (-2.5f + 1.5f * f),
           w2 = f * (0.5f + f * (2 - 1.5f * f)), w3 = f * f * (-0.5f + 0.5f * f), w12 = w1 + w2;
    float2 p0 = (c - 1) / size, p3 = (c + 2) / size, p12 = (c + w2 / w12) / size;
    float3 mid = t.sample(smooth_s, p12).rgb;
    float3 l = t.sample(smooth_s, float2(p0.x, p12.y)).rgb, r = t.sample(smooth_s, float2(p3.x, p12.y)).rgb;
    float3 u = t.sample(smooth_s, float2(p12.x, p0.y)).rgb, d = t.sample(smooth_s, float2(p12.x, p3.y)).rgb;
    float wm = w12.x * w12.y, wl = w0.x * w12.y, wr = w3.x * w12.y, wu = w12.x * w0.y, wd = w12.x * w3.y;
    float3 sum = (mid * wm + l * wl + r * wr + u * wu + d * wd) / (wm + wl + wr + wu + wd);
    float4 gr = t.gather(smooth_s, uv, int2(0), component::x), gg = t.gather(smooth_s, uv, int2(0), component::y),
           gb = t.gather(smooth_s, uv, int2(0), component::z);
    float3 low(min(min(gr.x, gr.y), min(gr.z, gr.w)), min(min(gg.x, gg.y), min(gg.z, gg.w)), min(min(gb.x, gb.y), min(gb.z, gb.w)));
    float3 high(max(max(gr.x, gr.y), max(gr.z, gr.w)), max(max(gg.x, gg.y), max(gg.z, gg.w)), max(max(gb.x, gb.y), max(gb.z, gb.w)));
    float3 room = 0.25f * (high - low);
    return mix(t.sample(smooth_s, uv).rgb, clamp(sum, low - room, high + room), 0.50f);
}

// A picture for a moment after the newest frame: 1 + `t` frames from the older one, with what moves going on as it moved. The
// newest frame is on the screen by then, so nothing waits for the next one. There is no second frame to look behind things
// with: where something moved away, what lies beside it is drawn on.
kernel void sx_ahead(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]],
                     texture2d<float> b_depth [[texture(2)]], texture2d<float> b_motion [[texture(3)]],
                     texture2d<float> b_tiles [[texture(4)]], texture2d<float> still [[texture(5)]],
                     texture2d<float, access::write> out [[texture(6)]], texture2d<float> whole [[texture(7)]],
                     constant Moment &m [[buffer(0)]], device const uint *cells [[buffer(1)]], uint2 at [[thread_position_in_grid]])
{
    float2 p = (float2(at) + 0.5f) / float2(out.get_width(), out.get_height());
    // `whole` has the HUD where the title drew it apart from the world, and is the same picture otherwise.
    float3 full = whole.read(at).rgb, apart = abs(full - b.read(at).rgb);
    if (max3(apart.r, apart.g, apart.b) > 0.012f || text_at(p, a, b, still)) { out.write(float4(full, 1), at); return; }
    float2 size(b_depth.get_width(), b_depth.get_height());
    Side newer = { b_depth, b_motion, b_tiles, cells };
    Hit h = search(newer, p, -m.t, size, m);
    float2 from = h.at;
    if (h.miss >= 0.75f) {
        // Uncovered. The thing that stood here moved on, so what fills the place lies where it came from, farther back. Going
        // that way, the first such place; and where the newest frame shows its surface for here, that.
        float gone = near_of(b_depth.sample(point_s, p).r, m.reversed);
        float2 v = b_motion.sample(point_s, p).rg * m.scale;
        // Its own edge is a little further than its depth says, and a thin thing may stand beside this pixel.
        for (int i = 0; i < 4; i++) {
            float2 x = p + float2(i & 1 ? 2 : -2, i & 2 ? 2 : -2) / size;
            float n = near_of(b_depth.sample(point_s, x).r, m.reversed);
            if (n > gone) { gone = n; v = b_motion.sample(point_s, x).rg * m.scale; }
        }
        float2 step = (v - h.move) * m.t;
        if (dot(step * size, step * size) < 4) step = v * m.t;
        float far = max(length(step * size), 1e-3f);
        step *= max(far + 4, 8.0f) / far;
        float best = 1e9f;
        for (int i = 1; i <= 10; i++) for (int side = 1; side >= -1; side -= 2) {
            float2 x = p + step * (float(side) * float(i) / 8);
            if (!inside(x)) continue;
            float n = near_of(b_depth.sample(point_s, x).r, m.reversed);
            float2 src = p + m.t * b_motion.sample(point_s, x).rg * m.scale;
            float there = near_of(b_depth.sample(point_s, src).r, m.reversed);
            // What it would show is hidden in the newest frame as well: take the place itself.
            float2 take = !inside(src) || there > n * 1.2f + 1e-6f ? x : src;
            float cost = float(i) + (side < 0 ? 4 : 0) + (n > gone * 0.87f ? 40 + 100 * n : 0);
            if (cost < best) { best = cost; from = take; }
        }
    }
    // The last pixels beside something nearer have some of its colour. It moved on, so they come from a step further away.
    float own = near_of(b_depth.sample(point_s, from).r, m.reversed);
    float2 px = 1 / size, away = 0;
    for (int i = 0; i < 8; i++) {
        float2 o = float2(i < 3 ? -1 : i < 5 ? 0 : 1, i < 3 ? i - 1 : i < 5 ? (i == 3 ? -1 : 1) : i - 6);
        if (near_of(b_depth.sample(point_s, from + o * px * 1.2f).r, m.reversed) > own * 1.2f + 1e-6f) away -= o;
    }
    if (any(away != 0)) from += normalize(away) * px * 1.6f;
    float3 c = sharp_at(b, saturate(from));
    // Text is not part of the surface under it: the older frame has that surface somewhere else.
    if (text_at(from, a, b, still)) {
        float2 old = from + h.move;
        c = inside(old) && !text_at(old, a, b, still) ? sharp_at(a, old) : b.read(at).rgb;
    }
    out.write(float4(c, 1), at);
}
)METAL";

typedef struct { vector_float2 scale; float part; vector_uint2 grid; } fg_ahead_throw;
typedef struct { float t, pad; vector_float2 scale; uint32_t reversed; } fg_ahead_moment;
static id<MTLComputePipelineState> fg_ahead_pso[5];     // field, clear, throw, still, ahead
static id<MTLTexture> fg_ahead_tiles, fg_ahead_mask, fg_ahead_was;    // what stands still, and the same one real frame ago
static id<MTLBuffer> fg_ahead_cells;                    // one part for each made frame
static NSUInteger fg_ahead_part;                        // bytes of one

static BOOL fg_ahead_on(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *e = getenv("WINMAC_FG_AHEAD");
        if (!e || strcmp(e, "1")) return;
        NSError *err = nil;
        id<MTLLibrary> lib = [device newLibraryWithSource:FG_AHEAD_SOURCE options:nil error:&err];
        NSArray *names = @[@"sx_field", @"sx_clear", @"sx_throw", @"sx_still", @"sx_ahead"];
        id<MTLComputePipelineState> all[5] = {nil};
        for (int i = 0; lib && i < 5; i++) all[i] = [device newComputePipelineStateWithFunction:[lib newFunctionWithName:names[i]] error:&err];
        if (!all[0] || !all[1] || !all[2] || !all[3] || !all[4]) {
            fprintf(stderr, "winmac_metal: WINMAC_FG_AHEAD is off: %s\n", err.localizedDescription.UTF8String ?: "?");
            return;
        }
        for (int i = 4; i >= 0; i--) fg_ahead_pso[i] = all[i];
        fprintf(stderr, "winmac_metal: made frames go ahead of the newest real one, which waits for nothing (WINMAC_FG_AHEAD)\n");
    });
    return fg_ahead_pso[0] != nil;
}

// How many pictures one real frame gets, and how far ahead each is in frames. Enough for a frame that takes longer than usual;
// past one and a half frames a prediction is worth little, and the last one stays.
// Six at the most: a real frame and its pictures, and what is left of the ones before, fit the textures of fg-line.h.
enum { FG_AHEAD_MAX = 6 };
static int fg_ahead_count(double usual, double took, double every, double *at)
{
    if (took < 0.008) took = 0.008;
    int n = 1;
    at[0] = fmin(every / took, 1.5);
    while (n < FG_AHEAD_MAX && (n + 1) * every < usual * 1.6 && (n + 1) * every < took * 1.5) { n++; at[n - 1] = n * every / took; }
    for (int i = 0; i < n; i++) fg_multi_last_at[i] = at[i];
    return n;
}

// 2x and 3x: one or two pictures after the real frame, at even steps of a usual frame, each at the refresh it will be seen at.
// One that the screen has no refresh for before the next real frame is not made: 3x at 30 a second on a screen of 60 has
// room for one. `due`, by turn, is when each is shown.
static int fg_ahead_steps(double usual, double took, double refresh, int mult, double *at, double *due)
{
    if (took < 0.008) took = 0.008;
    int n = 0, last = 0;
    for (int i = 1; i < mult; i++) {
        int k = (int)lrint(i * usual / mult / refresh);
        if (k <= last) k = last + 1;
        if (n && k * refresh > usual - 0.5 * refresh) break;
        last = k;
        due[n + 1] = k * refresh;
        at[n++] = fmin(k * refresh / took, 1.5);
    }
    for (int i = 0; i < n; i++) fg_multi_last_at[i] = at[i];
    return n;
}

// Textures and room for the frames of `m`. NO: none this time.
static BOOL fg_ahead_ready_for(const struct fg_multi *m, id<MTLTexture> depth)
{
    NSUInteger w = m->cur.width, h = m->cur.height, gw = (depth.width + 7) / 8, gh = (depth.height + 7) / 8;
    BOOL made = NO;
    id<MTLTexture> (^texture)(id<MTLTexture>, MTLPixelFormat, NSUInteger, NSUInteger) = ^(id<MTLTexture> old, MTLPixelFormat f, NSUInteger x, NSUInteger y) {
        if (old && old.width == x && old.height == y) return old;
        if (old) defer_unresident(old);
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:f width:x height:y mipmapped:NO];
        d.storageMode = MTLStorageModePrivate;
        d.hazardTrackingMode = MTLHazardTrackingModeUntracked;
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        id<MTLTexture> t = [device newTextureWithDescriptor:d];
        if (t) make_resident(t);
        return t;
    };
    id<MTLTexture> tiles = texture(fg_ahead_tiles, MTLPixelFormatRGBA16Float, gw, gh), last = texture(fg_ahead_mask, MTLPixelFormatR8Unorm, w, h),
                   mask = texture(fg_ahead_was, MTLPixelFormatR8Unorm, w, h);
    made = tiles != fg_ahead_tiles || last != fg_ahead_mask || mask != fg_ahead_was;
    fg_ahead_tiles = tiles; fg_ahead_mask = mask; fg_ahead_was = last;  // the one of the frame before is read, the other written
    fg_ahead_part = (gw * gh * 4 + 255) & ~(NSUInteger)255;
    if (fg_ahead_cells.length < fg_ahead_part * FG_MULTI_MAX) {
        if (fg_ahead_cells) defer_unresident(fg_ahead_cells);
        fg_ahead_cells = [device newBufferWithLength:fg_ahead_part * FG_MULTI_MAX options:MTLResourceStorageModePrivate | MTLResourceHazardTrackingModeUntracked];
        if (fg_ahead_cells) make_resident(fg_ahead_cells);
        made = YES;
    }
    if (!tiles || !mask || !last || !fg_ahead_cells) return NO;
    if (made) {
        os_unfair_lock_lock(&residency_lock);
        drain_pending_residency();
        if (residency_dirty) { pace_residency(residency); if (keep_ms() || detach_on()) keep_resident(); residency_dirty = 0; }
        os_unfair_lock_unlock(&residency_lock);
    }
    if (m->retain) { [m->retain addObject:tiles]; [m->retain addObject:mask]; [m->retain addObject:last]; [m->retain addObject:fg_ahead_cells]; }
    return YES;
}

// A texture to draw a made picture into, or nil when none is free at this moment. The title never waits for one.
static id<MTLTexture> fg_ahead_take(CAMetalLayer *to, int *place)
{
    dispatch_semaphore_t next = fg_line_sem[fg_line_next % fg_line_ring()];
    if (dispatch_semaphore_wait(next, DISPATCH_TIME_NOW)) return nil;
    dispatch_semaphore_signal(next);
    return fg_line_take(to, place);
}

// Showing them. The thread of fg-line.h does it: a real frame at once, each made one at its time after it, and none of them
// once a newer real frame is done.
static _Atomic u64 fg_ahead_done;           // the newest real frame that is finished
static dispatch_semaphore_t fg_ahead_news;
static u64 fg_ahead_frame;                  // guarded by submit_lock
static u64 fg_ahead_copied;                 // the main queue's event when the real frame may be shown; the same
static double fg_ahead_since;               // when the last real frame was handed to the screen; that thread's
static _Atomic u64 fg_ahead_dropped;

static double fg_ahead_clock(void) { return (double)now_ns() * 1e-9; }
static void fg_ahead_finished(u64 frame)
{
    u64 was = atomic_load(&fg_ahead_done);
    while (was < frame && !atomic_compare_exchange_weak(&fg_ahead_done, &was, frame)) {}
    dispatch_semaphore_signal(fg_ahead_news);
}
// `ev` reaches `value` when the picture of the real frame `frame` is drawn.
static void fg_ahead_watch(id<MTLSharedEvent> ev, u64 value, u64 frame)
{
    static MTLSharedEventListener *listener;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        fg_ahead_news = dispatch_semaphore_create(0);
        listener = [[MTLSharedEventListener alloc] initWithDispatchQueue:dispatch_queue_create("silvex.ahead", dispatch_queue_attr_make_with_qos_class(
            DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0))];
    });
    [ev notifyListener:listener atValue:value block:^(__unused id<MTLSharedEvent> e, __unused uint64_t v) { fg_ahead_finished(frame); }];
}
// Waits until `due`. NO: a newer real frame is done, so this picture is no longer wanted.
static BOOL fg_ahead_wait(u64 frame, double due)
{
    for (;;) {
        if (atomic_load(&fg_ahead_done) > frame) return NO;
        double left = due - fg_ahead_clock();
        if (left <= 0) return YES;
        dispatch_semaphore_wait(fg_ahead_news, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(left * 1e9)));
    }
}
// `turn` 0: the real frame, else which made one after it.
static void fg_ahead_show(CAMetalLayer *to, id<MTLTexture> t, int place, id<MTLSharedEvent> ev, u64 value, int limit_s, u64 frame, int turn, u64 began)
{
    atomic_fetch_add(&fg_line_left, 1);
    dispatch_semaphore_t sem = fg_line_sem[place];
    const double refresh = fg_refresh(), after = fg_ahead_exact() ? fg_ahead_due[turn] : turn * fg_every();
    dispatch_async(fg_line_queue, ^{
        @autoreleasepool {
            atomic_fetch_sub(&fg_line_left, 1);
            BOOL wanted = !turn || fg_ahead_wait(frame, fg_ahead_since + after - 0.6 * refresh);
            BOOL done = wanted && [ev waitUntilSignaledValue:value timeoutMS:(u64)limit_s * 1000ull];
            id<CAMetalDrawable> drawable = done ? [to nextDrawable] : nil;
            id<MTLCommandBuffer> cb = drawable ? [fg_line_gpu commandBuffer] : nil;
            if (!cb) {
                atomic_fetch_add(turn ? &fg_ahead_dropped : &fg_line_dropped, 1);
                dispatch_semaphore_signal(sem);
                return;
            }
            if (!turn) { fg_ahead_since = fg_ahead_clock(); atomic_store(&fg_line_real_ns, now_ns()); }
            MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
            pass.colorAttachments[0].texture = drawable.texture;
            pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
            pass.colorAttachments[0].storeAction = MTLStoreActionStore;
            id<MTLRenderCommandEncoder> enc = [cb renderCommandEncoderWithDescriptor:pass];
            [enc setRenderPipelineState:fg_line_copy];
            [enc setFragmentTexture:t atIndex:0];
            [enc drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
            [enc endEncoding];
            [cb addCompletedHandler:^(id<MTLCommandBuffer> ended) {
                if (ended.error && error_word) atomic_fetch_add(error_word, 1);
                dispatch_semaphore_signal(sem);
            }];
            if (pace_on()) pace_display(drawable, value, turn != 0);
            silvex_delay_watch(drawable, began);
            [cb presentDrawable:drawable];
            [cb commit];
            if (turn) fg_note_shown();
            u64 n = atomic_fetch_add(&fg_line_shown, 1) + 1;
            if (n % 600 == 0)
                fprintf(stderr, "winmac_metal: display line: %llu frames shown, %llu made ones not needed\n", n, atomic_load(&fg_ahead_dropped));
        }
    });
}

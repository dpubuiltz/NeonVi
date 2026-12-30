// SPDX-License-Identifier: GPL-3.0-or-later
// Silvex's counter, one box of two lines in the system font: "Silvex FPS - 40", then "CPU - 14% GPU - 24%". SILVEX_HUD=0 keeps WinMac's own.
// The glyphs are drawn once with AppKit and compiled into the program as 4-bit coverage, so the counter needs no
// texture, and a made frame can repeat it with nothing but the uniform. Lengths are half-points: the pixels of a
// Retina display. In a row's text a set top bit is a quiet label, and '_' is a gap as wide as a digit.
#import <IOKit/IOKitLib.h>
#include "silvex-live.h"
#include "silvex-delay.h"
// Letter by letter, not as words: renaming the program must not take one away.
#define SX_SET " _0123456789%:-CEFGHLMNPRSUVWacdefghiklmnorstuvwxy"
enum { SX_BIG = 46, SX_SMALL = 30, SX_PAD = 24, SX_ROW0 = 56, SX_ROW1 = 40 };
#define SX_MARK 0.75f // the name's size beside the figures'
static float sx_advance[2][sizeof(SX_SET)];

// SILVEX_HUD_LABEL=1: the name in the left corner while another counter, or none, is chosen. Silvex's own has it in its first line. The right
// corner stays free. SILVEX_HUD_OPACITY=1 to 100, or `hud=` in SILVEX_LIVE during play: how strongly both are drawn.
static int silvex_hud_label(void)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("SILVEX_HUD_LABEL"); on = e && !strcmp(e, "1"); }
    return on;
}
static int silvex_hud_on(void)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("SILVEX_HUD"); on = !e || strcmp(e, "0") != 0; }
    return on;
}

static NSString *const SX_SOURCE = @
    "#ifndef SVX_OUT_COLOUR\n"
    "#define out_colour(c) (c)\n"
    "#endif\n"
    "struct V { float4 position [[position]]; float2 uv; uint name [[flat]]; };\n"
    "struct Hud { float4 rect, inv_target, color; uint count0, fps_chars, count1, count2, count3, bar_on; float bar_frac, bar_w; uchar chars[128]; float2 mark_size; float mark_scale; uint mark0, mark1; float opacity; uint pad[2]; uchar mark[64]; };\n"
    "vertex V sx_vertex(uint id [[vertex_id]], constant Hud &h [[buffer(0)]]) {\n"
    "    bool name = id >= 6; id %= 6;\n"
    "    float2 k = float2(id == 1 || id == 3 || id == 4, id == 2 || id == 4 || id == 5), size = name ? h.mark_size : h.rect.zw;\n"
    "    float scale = name ? h.mark_scale : h.inv_target.w;\n"
    // The name is as far from the top as from the left; rect.y is where the figures start.
    "    float2 px = (name ? h.rect.xx : h.rect.xy) * h.inv_target.w + k * size * scale;\n"
    "    V o; o.position = float4(px.x * h.inv_target.x * 2 - 1, 1 - px.y * h.inv_target.y * 2, 0, 1); o.uv = k * size; o.name = name; return o;\n"
    "}\n"
    "static inline float texel(uint size, uint glyph, int2 p) {\n"
    "    int2 cell = kCell[size];\n"
    "    if (any(p < 0) || any(p >= cell)) return 0;\n"
    "    uint at = kStart[size] + (glyph * uint(cell.y) + uint(p.y)) * uint(cell.x) + uint(p.x);\n"
    "    return float((kInk[at >> 3] >> ((at & 7) * 4)) & 15) / 15;\n"
    "}\n"
    // How much ink of a run of letters lies at `at`, and whether it is a quiet one.
    "static inline float2 sx_run(constant uchar *s, uint n, uint size, float2 at) {\n"
    "    float2 best = 0;\n"
    "    if (at.x < -2 || at.y < 0 || at.y >= float(kCell[size].y)) return best;\n"
    "    for (uint i = 0; i < n && at.x >= -2; i++) {\n"
    "        uint raw = s[i], glyph = raw & 127;\n"
    "        float w = kAdvance[size][glyph];\n"
    // Two neighbours can reach into each other's cell by a pixel, so ink is looked for a little past the advance.
    "        if (at.x < w + 2) {\n"
    "            float2 t = at + float2(2, 0) - 0.5; int2 b = int2(floor(t)); float2 f = t - float2(b);\n"
    "            float ink = mix(mix(texel(size, glyph, b), texel(size, glyph, b + int2(1, 0)), f.x),\n"
    "                            mix(texel(size, glyph, b + int2(0, 1)), texel(size, glyph, b + int2(1, 1)), f.x), f.y);\n"
    "            if (ink > best.x) best = float2(ink, raw & 128 ? 1 : 0);\n"
    "        }\n"
    "        at.x -= w;\n"
    "    }\n"
    "    return best;\n"
    "}\n"
    // Ours: a plate that leans forward, with a neon edge. The frames shown in large figures, beside them those the game
    // drew itself and the two chips, and below them six stars that fill as the frame rate rises.
    "static inline float sx_star(float2 s) {\n"
    "    const float an = 0.62831853, tip = 1, dent = 0.40;\n"
    "    float way = atan2(s.x, -s.y), turn = abs(way - 2 * an * rint(way / (2 * an)));\n"
    "    float2 e = length(s) * float2(cos(turn), sin(turn));\n"
    "    return dot(e - float2(tip, 0), normalize(float2(dent * sin(an), tip - dent * cos(an))));\n"
    "}\n"
    "fragment float4 sx_fragment(V v [[stage_in]], constant Hud &h [[buffer(0)]]) {\n"
    "    const float slope = 0.20;\n"
    "    float2 size2 = v.name ? h.mark_size : h.rect.zw, mid = size2 * 0.5, p = v.uv;\n"
    "    p.x += (p.y - mid.y) * slope;\n"
    "    float edge = mid.y * slope + 1, left = p.x - edge, right = size2.x - edge - p.x;\n"
    "    float inside = clamp(min(min(left, right), min(p.y, size2.y - p.y)) + 0.5, 0.0f, 1.0f);\n"
    "    if (inside <= 0) discard_fragment();\n"
    "    uint tones = h.fps_chars & 0xFFFFFF;\n"
    "    float3 tone0 = float3((tones >> 16) & 255, (tones >> 8) & 255, tones & 255) / 255;\n"
    "    float3 tone1 = float3((h.bar_on >> 16) & 255, (h.bar_on >> 8) & 255, h.bar_on & 255) / 255;\n"
    "    float across = clamp(left / (size2.x - 2 * edge), 0.0f, 1.0f);\n"
    "    float4 c = float4(tone0 * 0.16 * exp(-left * 0.022), mix(0.84f, 0.50f, across));\n"
    "    c = mix(c, float4(mix(tone1, tone0, clamp(p.y / size2.y, 0.0f, 1.0f)), 1), clamp(6.5 - left, 0.0f, 1.0f));\n"
    "    const float3 plain = float3(1), quiet = float3(0.72, 0.70, 0.78);\n"
    "    float tx = edge + 22;\n"
    "    if (v.name) {\n"
    "        float2 s = (p - float2(tx + 17, mid.y)) / 17;\n"
    "        float sd = sx_star(s);\n"
    "        c.rgb += tone0 * 0.8 * exp(-max(sd, 0.0f) * 5);\n"
    "        c = mix(c, float4(1), clamp(0.5 - sd * 17, 0.0f, 1.0f));\n"
    "        c = mix(c, float4(plain, 1), sx_run(h.mark, h.mark0, 0, float2(p.x - tx - 46, p.y - (mid.y - 28))).x);\n"
    "    } else {\n"
    "        float zb = h.color.x, zc = h.color.y;\n"
    "        c = mix(c, float4(plain, 1), sx_run(h.chars, h.count0, 0, float2(p.x - tx, p.y - 9)).x);\n"
    "        uint row = p.y < 38 ? 0 : 1;\n"
    "        float y = p.y - (row ? 35 : 3);\n"
    "        float2 t = sx_run(h.chars + 32 + 32 * row, row ? h.count2 : h.count1, 1, float2(p.x - zb, y));\n"
    "        c = mix(c, float4(mix(plain, row ? quiet : tone1, t.y), 1), t.x);\n"
    "        t = sx_run(h.chars + 96 + 3 * row, 3, 1, float2(p.x - zc, y));\n"
    "        c = mix(c, float4(quiet, 1), t.x);\n"
    "        float from = zc + h.bar_frac + 14, part = row ? h.color.w : h.color.z, x = p.x - from;\n"
    "        float bar = clamp(min(min(x, h.bar_w - x), min(y - 14, 26 - y)) + 0.5, 0.0f, 1.0f);\n"
    "        c = mix(c, float4(1), bar * 0.17);\n"
    "        if (part >= 0) c = mix(c, float4(mix(tone0, tone1, clamp(x / h.bar_w, 0.0f, 1.0f)), 1), bar * clamp(part * h.bar_w - x + 0.5, 0.0f, 1.0f));\n"
    "        float gap = 38, lit = float(h.fps_chars >> 24) / 255 * 6, at = (p.x - tx) / gap, n = clamp(floor(at), 0.0f, 5.0f);\n"
    "        float2 s = (float2(p.x - tx - (n + 0.5) * gap, p.y - 95)) / 17;\n"
    "        s.x -= s.y * slope;\n"
    "        float sd = sx_star(s), fill = clamp(lit - n, 0.0f, 1.0f);\n"
    "        c.rgb += tone0 * fill * 0.75 * exp(-max(sd, 0.0f) * 4.5) * step(p.x, tx + 6 * gap + 10);\n"
    "        c = mix(c, float4(0, 0, 0, 1), clamp(0.5 - (sd - 0.17) * 17, 0.0f, 1.0f) * 0.85);\n"
    "        c = mix(c, float4(mix(float3(0.30, 0.28, 0.34), float3(1), step(s.x * 0.5 + 0.5, fill + 0.001)), 1), clamp(0.5 - sd * 17, 0.0f, 1.0f));\n"
    "    }\n"
    "    return float4(out_colour(c.rgb), c.a * inside * h.opacity);\n"
    "}\n";

// The glyphs of both sizes as Metal source.
static NSString *sx_atlas(void)
{
    NSMutableString *cells = [NSMutableString string], *starts = [NSMutableString string], *advances = [NSMutableString string], *ink = [NSMutableString string];
    size_t total = 0, n = sizeof(SX_SET) - 1;
    uint32_t word = 0;
    for (int s = 0; s < 2; s++) {
        size_t h = s ? SX_ROW1 : SX_ROW0, w = 0;
        NSFont *font = [NSFont monospacedDigitSystemFontOfSize:s ? SX_SMALL : SX_BIG weight:s ? NSFontWeightMedium : NSFontWeightSemibold];
        NSDictionary *look = @{ NSFontAttributeName: font, NSForegroundColorAttributeName: NSColor.whiteColor };
        for (size_t g = 0; g < n; g++) {
            char ch = SX_SET[g] == '_' ? '0' : SX_SET[g];
            sx_advance[s][g] = (float)[[NSString stringWithFormat:@"%c", ch] sizeWithAttributes:look].width;
            w = MAX(w, (size_t)ceilf(sx_advance[s][g]) + 4);
            [advances appendFormat:@"%s%.3ff", g ? "," : (s ? "},{" : "{"), sx_advance[s][g]];
        }
        [cells appendFormat:@"%sint2(%zu,%zu)", s ? "," : "", w, h];
        [starts appendFormat:@"%s%zu", s ? "," : "", total];
        CGColorSpaceRef gray = CGColorSpaceCreateDeviceGray();
        uint8_t *plane = calloc(w, h);
        CGContextRef context = plane ? CGBitmapContextCreate(plane, w, h, 8, w, gray, (CGBitmapInfo)kCGImageAlphaNone) : NULL;
        CGColorSpaceRelease(gray);
        if (!context) { free(plane); return nil; }
        CGContextSetShouldSmoothFonts(context, false);
        for (size_t g = 0; g < n; g++) {
            memset(plane, 0, w * h);
            if (SX_SET[g] != ' ' && SX_SET[g] != '_') {
                [NSGraphicsContext saveGraphicsState];
                NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:context flipped:NO];
                [[NSString stringWithFormat:@"%c", SX_SET[g]] drawAtPoint:NSMakePoint(2, floor(((double)h - (font.ascender - font.descender)) / 2)) withAttributes:look];
                [NSGraphicsContext restoreGraphicsState];
            }
            for (size_t i = 0; i < w * h; i++, total++) {
                word |= (uint32_t)((plane[i] + 8) / 17) << ((total & 7) * 4);
                if ((total & 7) == 7) { [ink appendFormat:@"%u,", word]; word = 0; }
            }
        }
        CGContextRelease(context);
        free(plane);
    }
    [ink appendFormat:@"%u", word];
    return [NSString stringWithFormat:@"#include <metal_stdlib>\nusing namespace metal;\nconstant int2 kCell[2] = {%@};\nconstant uint kStart[2] = {%@};\n"
            "constant float kAdvance[2][%zu] = {%@}};\nconstant uint kInk[] = {%@};\n", cells, starts, n, advances, ink];
}

// `d` blends as WinMac's counter does. Nil leaves that one in place.
static id<MTLRenderPipelineState> silvex_hud_pipeline(MTLRenderPipelineDescriptor *d, BOOL hdr)
{
    NSError *e = nil;
    NSString *atlas = sx_atlas();
    id<MTLLibrary> library = !atlas ? nil : hdr ? hdr_library([atlas stringByAppendingString:SX_SOURCE], 1, &e)
                                  : [device newLibraryWithSource:[atlas stringByAppendingString:SX_SOURCE] options:nil error:&e];
    d.vertexFunction = [library newFunctionWithName:@"sx_vertex"];
    d.fragmentFunction = [library newFunctionWithName:@"sx_fragment"];
    id<MTLRenderPipelineState> made = d.vertexFunction && d.fragmentFunction ? [device newRenderPipelineStateWithDescriptor:d error:&e] : nil;
    if (!made) fprintf(stderr, "silvex_metal: Silvex counter unavailable: %s\n", e.localizedDescription.UTF8String ?: "no font");
    return made;
}

// The whole Mac's GPU use, as Activity Monitor has it, read twice a second away from the frame. -1: not known.
static _Atomic int sx_gpu = -1;
static void sx_watch_gpu(void)
{
    static dispatch_source_t timer;
    if (timer) return;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 2, NSEC_PER_SEC / 10);
    dispatch_source_set_event_handler(timer, ^{
        static double mean = -1;
        io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"));
        if (!service) return;
        NSDictionary *facts = CFBridgingRelease(IORegistryEntryCreateCFProperty(service, CFSTR("PerformanceStatistics"), NULL, 0));
        IOObjectRelease(service);
        NSNumber *use = [facts isKindOfClass:NSDictionary.class] ? facts[@"Device Utilization %"] : nil;
        if (![use isKindOfClass:NSNumber.class]) return;
        mean = mean < 0 ? use.doubleValue : mean * 0.6 + use.doubleValue * 0.4;
        atomic_store(&sx_gpu, (int)lround(MIN(100, MAX(0, mean))));
    });
    dispatch_resume(timer);
}

// Adds `text` to a row; returns its width.
static float sx_put_in(uint8_t *chars, int row, uint32_t *n, const char *text, int quiet)
{
    float w = 0;
    for (; *text && *n < 32; text++) {
        const char *at = strchr(SX_SET, *text);
        uint8_t g = at ? (uint8_t)(at - SX_SET) : 0;
        chars[32 * row + (*n)++] = g | (quiet ? 0x80 : 0);
        w += sx_advance[row ? 1 : 0][g];
    }
    return w;
}

static float sx_put(struct fps_hud_uniform *hud, int row, uint32_t *n, const char *text, int quiet) { return sx_put_in(hud->chars, row, n, text, quiet); }

// `real`: frames the title rendered a second, `shown`: those and the made ones, below 0 when none are being made.
static void silvex_fill_hud(struct fps_hud_uniform *hud, double real, double shown, double cpu)
{
    char text[32];
    memset(hud, 0, sizeof *hud);
    // SVX_METAL_HUD_SCALE=1 to 6, as for WinMac's counter: 2 is its normal size.
    static float scale;
    if (!scale) { const char *e = getenv("SVX_METAL_HUD_SCALE"); int v = e ? atoi(e) : 0; scale = v >= 1 && v <= 6 ? (float)v / 2 : 1; }
    hud->rect[0] = hud->rect[1] = 24;
    hud->inv_target[2] = 2;
    hud->inv_target[3] = scale;
    silvex_live_watch();
    static float started;
    if (!started) { const char *e = getenv("SILVEX_HUD_OPACITY"); int v = e ? atoi(e) : 0; started = v >= 1 && v <= 100 ? (float)v / 100 : 1; }
    int live = atomic_load(&silvex_live_hud);
    hud->opacity = live ? (float)live / 100 : started;
    static unsigned tones[2];
    if (!tones[0]) { const char *e = getenv("SILVEX_HUD_TONES"); if (!e || sscanf(e, "%x %x", &tones[0], &tones[1]) != 2) { tones[0] = 0xFF2F92; tones[1] = 0xFF86C6; } }
    hud->fps_chars = tones[0]; hud->bar_on = tones[1];
    if (silvex_hud_label() && !fps_overlay_enabled()) {
        float w = sx_put_in(hud->mark, 0, &hud->mark0, "Silvex", 0);
        hud->mark_size[0] = ceilf(w) + 2 * 10 + 22 + 46 + 24;
        hud->mark_size[1] = 32 + SX_ROW0;
        hud->mark_scale = scale * SX_MARK;
    }
    if (!fps_overlay_enabled()) return; // the figures' rectangle stays empty
    sx_watch_gpu();
    int made = shown >= 0;
    double rate = made ? shown : real;
    if (rate >= 0) snprintf(text, sizeof text, "%d", (int)lround(MIN(rate, 999))); else snprintf(text, sizeof text, "--");
    float big = sx_put(hud, 0, &hud->count0, text, 0), w1 = sx_put(hud, 1, &hud->count1, "FPS", 1), w2;
    if (made) { // the frames the game itself drew, beside those shown
        w2 = sx_put(hud, 2, &hud->count2, "Real ", 1);
        snprintf(text, sizeof text, "%d", (int)lround(MIN(MAX(real, 0), 999)));
        w2 += sx_put(hud, 2, &hud->count2, text, 0);
    } else w2 = sx_put(hud, 2, &hud->count2, "Silvex", 1);
    float label = sx_put(hud, 3, &hud->count3, "CPU", 1);
    label = MAX(label, sx_put(hud, 3, &hud->count3, "GPU", 1));
    int gpu = atomic_load(&sx_gpu);
    hud->bar_frac = label; hud->bar_w = 104;
    // Six full stars are 60 frames a second.
    hud->fps_chars |= (unsigned)lround(MIN(MAX(rate, 0), 60) / 60 * 255) << 24;
    hud->color[0] = 13.4f + 22 + big + 16; hud->color[1] = hud->color[0] + MAX(w1, w2) + 30;
    hud->color[2] = cpu >= 0 ? (float)MIN(cpu, 100) / 100 : -1; hud->color[3] = gpu >= 0 ? (float)gpu / 100 : -1;
    hud->rect[2] = ceilf(hud->color[1] + label + 14 + hud->bar_w) + 34;
    hud->rect[3] = 124;
}

// `SVX_METALFX_FG_LINE=1` (off unless set): 3x and 4x show their frames from a thread of their own.
//
// A layer has three drawables, and 4x shows four frames for each rendered one. The submit worker took them one by one
// with `submit_lock` held, so in every frame it stood in nextDrawable until the screen had shown an earlier one, and
// nothing of the next frame reached the GPU meanwhile (MacBook Air M5: a present took 44 ms, the GPU idled 45 % of the
// time). Here the display queue draws each frame into a texture of the drawable's size, the worker goes on, and this
// thread copies them to drawables at their time. It adds one copy of the picture for each shown frame.
//
// More waiting than one rendered frame's `worth`: made frames are left out, so what is shown never falls far behind.

#include "silvex-delay.h"
#include "fg-line-log.h"
enum { FG_LINE_TEX = 12 };

// Textures in use: a rendered frame's worth and two.
static int fg_line_ring(void) { return fg_fill_on() ? FG_LINE_TEX : 6; }

static __strong id<MTLTexture> fg_line_tex[FG_LINE_TEX];
static dispatch_semaphore_t fg_line_sem[FG_LINE_TEX];
static dispatch_queue_t fg_line_queue;
static id<MTLCommandQueue> fg_line_gpu;
static id<MTLRenderPipelineState> fg_line_copy;
static MTLPixelFormat fg_line_format;
static u64 fg_line_next;            // guarded by submit_lock
static _Atomic u64 fg_line_shown, fg_line_dropped;
static _Atomic u64 fg_line_real_ns;  // when the last real frame went to the screen, for tools/macos/tests/fg-multi.sh

static BOOL fg_line_setup(MTLPixelFormat format)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *e = getenv("SVX_METALFX_FG_LINE");
        if (!e || strcmp(e, "1") || !fg_many()) return;
        NSError *err = nil;
        id<MTLLibrary> lib = [device newLibraryWithSource:@
            "#include <metal_stdlib>\n"
            "using namespace metal;\n"
            "struct V { float4 p [[position]]; float2 uv; };\n"
            "vertex V line_v(uint i [[vertex_id]]) {\n"
            "    float2 c = float2((i << 1) & 2, i & 2);\n"
            "    return { float4(c * float2(2, -2) + float2(-1, 1), 0, 1), c };\n"
            "}\n"
            "fragment float4 line_f(V v [[stage_in]], texture2d<float> t [[texture(0)]]) {\n"
            "    constexpr sampler s(filter::linear, address::clamp_to_edge);\n"
            "    return t.sample(s, v.uv);\n"
            "}\n" options:nil error:&err];
        MTLRenderPipelineDescriptor *pd = [MTLRenderPipelineDescriptor new];
        pd.vertexFunction = [lib newFunctionWithName:@"line_v"];
        pd.fragmentFunction = [lib newFunctionWithName:@"line_f"];
        pd.colorAttachments[0].pixelFormat = format;
        id<MTLRenderPipelineState> pso = lib ? [device newRenderPipelineStateWithDescriptor:pd error:&err] : nil;
        id<MTLCommandQueue> gpu = [device newCommandQueue];
        if (!pso || !gpu) {
            fprintf(stderr, "silvex_metal: SVX_METALFX_FG_LINE is off: %s\n", err.localizedDescription.UTF8String ?: "no queue");
            return;
        }
        for (int i = 0; i < FG_LINE_TEX; i++) fg_line_sem[i] = dispatch_semaphore_create(1);
        fg_line_queue = dispatch_queue_create("silvex.fg-line", dispatch_queue_attr_make_with_qos_class(
            DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
        fg_line_format = format;
        fg_line_gpu = gpu;
        fg_line_copy = pso;
        fprintf(stderr, "silvex_metal: 3x and 4x show their frames from a thread of their own (SVX_METALFX_FG_LINE)\n");
    });
    return fg_line_copy && fg_line_format == format;
}

// A texture to draw the next shown frame into, and its place in the ring. nil: none came free in time.
static id<MTLTexture> fg_line_take(CAMetalLayer *to, int *place)
{
    int i = (int)(fg_line_next % fg_line_ring());
    const u64 asked = fg_line_log_on() ? now_ns() : 0;
    if (dispatch_semaphore_wait(fg_line_sem[i], dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC))) return nil;
    if (asked) fg_line_log_texture(asked);
    CGSize size = to.drawableSize;
    NSUInteger w = (NSUInteger)size.width, h = (NSUInteger)size.height;
    id<MTLTexture> t = fg_line_tex[i];
    if (!t || t.width != w || t.height != h) {
        if (t) defer_unresident(t);
        t = nil;
        if (w && h) {
            MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:fg_line_format
                                                                                          width:w height:h mipmapped:NO];
            td.storageMode = MTLStorageModePrivate;
            td.hazardTrackingMode = MTLHazardTrackingModeUntracked;
            td.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
            t = [device newTextureWithDescriptor:td];
        }
        fg_line_tex[i] = t;
        if (!t) {
            dispatch_semaphore_signal(fg_line_sem[i]);
            return nil;
        }
        make_resident(t);
        os_unfair_lock_lock(&residency_lock);
        drain_pending_residency();
        if (residency_dirty) { pace_residency(residency); if (keep_ms() || detach_on()) keep_resident(); residency_dirty = 0; }
        os_unfair_lock_unlock(&residency_lock);
    }
    fg_line_next++;
    *place = i;
    return t;
}

// Shows `t` once `ev` has reached `value`, `apart` seconds or more after the one before. `began`: silvex-delay.h, 0 for a
// made frame.
static void fg_line_show(CAMetalLayer *to, id<MTLTexture> t, int place, id<MTLSharedEvent> ev, u64 value, int limit_s,
                         double apart, BOOL made, int worth, u64 began)
{
    atomic_fetch_add(&fg_line_left, 1);
    dispatch_semaphore_t sem = fg_line_sem[place];
    const BOOL each = fg_line_each();
    struct fg_line_times *times = &fg_pic_times[value & 255];
    if (each) *times = (struct fg_line_times){ .value = value, .made = made, .given = (double)now_ns() * 1e-9, .apart = apart };
    dispatch_async(fg_line_queue, ^{
        @autoreleasepool {
            if (each) times->turn = (double)now_ns() * 1e-9;
            // Counting this one: more than a rendered frame's worth, so the next one's are here already.
            const int most = worth + (fg_fill_on() ? 2 : 0);
            BOOL late = atomic_fetch_sub(&fg_line_left, 1) > most;
            const BOOL log = fg_line_log_on(), given = late, unborn = log && ev.signaledValue < value;
            BOOL done = [ev waitUntilSignaledValue:value timeoutMS:(u64)limit_s * 1000ull];
            // The title hands its next frame over while the GPU still draws this one, the more so the fuller the GPU is.
            // Those pictures are in the count above and wait for nothing yet. Each picture is one step of `ev`, so this
            // counts the drawn ones (SVX_FG_LINE_DRAWN=1).
            const BOOL drawn = (log || fg_line_drawn_now()) && ev.signaledValue >= value + (u64)most;
            if (fg_line_drawn_now()) late = drawn;
            const u64 asked = log ? now_ns() : 0;
            id<CAMetalDrawable> drawable = done && !(made && late) ? [to nextDrawable] : nil;
            if (log) fg_line_log_one(made, drawable != nil, given, drawn, unborn, drawable ? (double)(now_ns() - asked) * 1e-6 : 0);
            if (each) times->got = (double)now_ns() * 1e-9;
            id<MTLCommandBuffer> cb = drawable ? [fg_line_gpu commandBuffer] : nil;
            if (!cb) {
                atomic_fetch_add(&fg_line_dropped, 1);
                dispatch_semaphore_signal(sem);
                return;
            }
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
                if (each) { times->copy0 = ended.GPUStartTime; times->copy1 = ended.GPUEndTime; }
                if (ended.error && error_word) atomic_fetch_add(error_word, 1);
                dispatch_semaphore_signal(sem);
            }];
            if (pace_on()) pace_display(drawable, value, made);
            silvex_delay_watch(drawable, began);
            if (log) fg_line_log_screen(drawable, began);
            if (each) [drawable addPresentedHandler:^(id<MTLDrawable> d) {
                times->shown = d.presentedTime;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ fg_line_print(value); });
            }];
            if (apart > 0) [cb presentDrawable:drawable afterMinimumDuration:apart];
            else [cb presentDrawable:drawable];
            [cb commit];
            if (made) fg_note_shown(); else atomic_store(&fg_line_real_ns, now_ns());
            u64 n = atomic_fetch_add(&fg_line_shown, 1) + 1;
            if (n % 600 == 0)
                fprintf(stderr, "silvex_metal: display line: %llu frames shown, %llu left out\n", n, atomic_load(&fg_line_dropped));
        }
    });
}

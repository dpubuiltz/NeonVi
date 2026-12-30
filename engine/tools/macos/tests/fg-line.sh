#!/bin/sh
# WINMAC_METALFX_FG_LINE (tools/metal/bridge/fg-line.h) on a real, unseen layer: every picture comes to a drawable whole
# and in order, the caller does not wait for the screen, made pictures are left out when too many wait, a real one never
# is, and a new window size makes new textures.
set -eu
REPO="$(cd "$(dirname "$0")/../../.." && pwd)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/winmac-fg-line.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
cat > "$TMP/test.m" <<'OBJC'
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#include <assert.h>
#include <objc/runtime.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <time.h>
#include <unistd.h>
typedef uint64_t u64;
static id<MTLDevice> device;
static int fg_multiplier = 4;
static _Atomic u64 *error_word, errors;
static os_unfair_lock residency_lock = OS_UNFAIR_LOCK_INIT;
static int residency_dirty; static id residency;
static void drain_pending_residency(void) {}
static void pace_residency(id r) { (void)r; }
static int keep_ms(void) { return 0; } static int detach_on(void) { return 0; } static void keep_resident(void) {}
static void make_resident(id a) { (void)a; }
static int gone; static void defer_unresident(id a) { (void)a; gone++; }
static int pace_on(void) { return 0; } static void pace_display(id<MTLDrawable> d, u64 f, int g) { (void)d; (void)f; (void)g; }
static uint64_t now_ns(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
static _Atomic int noted; static void fg_note_shown(void) { atomic_fetch_add(&noted, 1); }
static _Atomic int fg_line_left; static BOOL fill; static BOOL fg_fill_on(void) { return fill; }
static BOOL fg_many(void) { return fg_multiplier > 2; }
#include "fg-line.h"

// Hands out textures of its own in place of a screen's, each only after `hold` microseconds.
@interface Shown : NSObject <CAMetalDrawable>
@property (nonatomic, strong) id<MTLTexture> texture; @property (nonatomic, weak) CAMetalLayer *layer;
@end
static NSMutableArray<id<MTLTexture>> *seen; static useconds_t hold;
@implementation Shown
- (void)present {} - (void)presentAtTime:(CFTimeInterval)t { (void)t; } - (void)presentAfterMinimumDuration:(CFTimeInterval)t { (void)t; }
- (void)addPresentedHandler:(MTLDrawablePresentedHandler)h { (void)h; }
- (CFTimeInterval)presentedTime { return 0; } - (NSUInteger)drawableID { return 0; }
@end
@interface Layer : CAMetalLayer
@end
@implementation Layer
- (id<CAMetalDrawable>)nextDrawable {
    usleep(hold);
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
        width:(NSUInteger)self.drawableSize.width height:(NSUInteger)self.drawableSize.height mipmapped:NO];
    d.usage = MTLTextureUsageRenderTarget; d.storageMode = MTLStorageModeShared;
    Shown *s = [Shown new]; s.texture = [device newTextureWithDescriptor:d];
    @synchronized (seen) { [seen addObject:s.texture]; }
    return s;
}
@end
static double now(void) { return (double)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e9; }
static void settle(void) { dispatch_sync(fg_line_queue, ^{}); id<MTLCommandBuffer> c = [fg_line_gpu commandBuffer]; [c commit]; [c waitUntilCompleted]; usleep(20000); }

int main(void)
{
    @autoreleasepool {
        device = MTLCreateSystemDefaultDevice();
        if (!device) { puts("fg-line: no Metal device; skipping"); return 0; }
        error_word = &errors; seen = [NSMutableArray new];
        BOOL on = fg_line_setup(MTLPixelFormatBGRA8Unorm);
        assert(on == (getenv("WINMAC_METALFX_FG_LINE") != NULL));
        if (!on) { puts("fg-line: off PASS"); return 0; }
        assert(!fg_line_setup(MTLPixelFormatRGBA16Float));
        // The drawables here are no screen's, and Metal presents only those: presenting one does nothing.
        Class cb_class = object_getClass([fg_line_gpu commandBuffer]);
        method_setImplementation(class_getInstanceMethod(cb_class, @selector(presentDrawable:)),
                                 imp_implementationWithBlock(^(id me, id d) { (void)me; (void)d; }));
        method_setImplementation(class_getInstanceMethod(cb_class, @selector(presentDrawable:afterMinimumDuration:)),
                                 imp_implementationWithBlock(^(id me, id d, CFTimeInterval t) { (void)me; (void)d; (void)t; }));
        Layer *layer = [Layer layer]; layer.drawableSize = CGSizeMake(64, 32);
        id<MTLCommandQueue> q = [device newCommandQueue]; id<MTLSharedEvent> ev = [device newSharedEvent];
        __block u64 value = 0;
        BOOL (^frame)(int, BOOL) = ^BOOL(int shade, BOOL made) {
            int place; id<MTLTexture> t = fg_line_take(layer, &place);
            if (!t) return NO;
            id<MTLCommandBuffer> cb = [q commandBuffer];
            MTLRenderPassDescriptor *p = [MTLRenderPassDescriptor renderPassDescriptor];
            p.colorAttachments[0].texture = t; p.colorAttachments[0].loadAction = MTLLoadActionClear;
            p.colorAttachments[0].storeAction = MTLStoreActionStore;
            p.colorAttachments[0].clearColor = MTLClearColorMake(shade / 255.0, 0, 0, 1);
            [[cb renderCommandEncoderWithDescriptor:p] endEncoding];
            [cb encodeSignalEvent:ev value:++value]; [cb commit];
            fg_line_show(layer, t, place, ev, value, 2, 0, made, 4, made ? 0 : 1);
            return YES;
        };
        int (^shade)(NSUInteger) = ^int(NSUInteger i) { uint8_t b[4]; [seen[i] getBytes:b bytesPerRow:256 fromRegion:MTLRegionMake2D(seen[i].width - 1, 3, 1, 1) mipmapLevel:0]; return b[2]; };
        // Forty pictures, one rendered frame's worth at a time: all of them, in order.
        for (int f = 0; f < 10; f++) { for (int i = 0; i < 4; i++) assert(frame(4 * f + i + 1, i < 3)); settle(); }
        assert(seen.count == 40 && atomic_load(&noted) == 30);
        for (NSUInteger i = 0; i < 40; i++) assert(shade(i) == (int)i + 1);
        // A slow screen does not hold the caller of one frame's worth up.
        [seen removeAllObjects]; hold = 30000;
        double t = now(); for (int i = 0; i < 4; i++) assert(frame(i + 1, i < 3)); double took = now() - t;
        settle(); assert(seen.count == 4 && took < 0.03);
        // Far more than the screen takes: made pictures go, real ones all come, still in order.
        [seen removeAllObjects];
        for (int f = 0; f < 8; f++) for (int i = 0; i < 4; i++) assert(frame(4 * f + i + 1, i < 3));
        settle(); int real = 0, last = 0;
        for (NSUInteger i = 0; i < seen.count; i++) { int s = shade(i); assert(s > last); last = s; real += s % 4 == 0; }
        assert(real == 8 && seen.count < 32 && seen.count + atomic_load(&fg_line_dropped) == 32);
        printf("fg-line: %.1f ms to hand over four pictures, %lu of 32 shown on a slow screen, every real one\n", took * 1e3, (unsigned long)seen.count);
        // A new size.
        [seen removeAllObjects]; hold = 0; layer.drawableSize = CGSizeMake(96, 48);
        for (int i = 0; i < 6; i++) { assert(frame(i + 1, NO)); settle(); }
        assert(gone == fg_line_ring() && gone == 6 && seen.count == 6 && seen[5].width == 96 && shade(5) == 6);
        assert(atomic_load(&errors) == 0);
        puts("fg-line: PASS");
    }
    return 0;
}
OBJC
/usr/bin/clang -arch arm64 -mmacosx-version-min=26.0 -O2 -fobjc-arc -Wall -Werror -Wno-unused-function -I "$REPO/tools/metal/bridge" "$TMP/test.m" \
    -framework Foundation -framework Metal -framework QuartzCore -o "$TMP/test"
env -u WINMAC_METALFX_FG_LINE "$TMP/test"
WINMAC_METALFX_FG_LINE=1 "$TMP/test"

#!/bin/sh
# esc-mouse.sh <work folder>: the bridge's own key handling. With WINMAC_ESC_MOUSE=1 plain Esc gives the pointer back,
# without it only Option+Esc and F6 do, and other keys never. The key reaches the title in every case. No game; the pointer
# is hidden for a moment. What it builds stays in the work folder.
set -eu
root="$(cd "$(dirname "$0")/../../.." && pwd)"
tmp="${1:?usage: esc-mouse.sh <work folder>}"
mkdir -p "$tmp"
sh "$root/tools/macos/metal-bridge.sh" "$tmp/out" none >/dev/null
sed -n '/^#import <AppKit\/AppKit.h>/,/^OBJC$/p' "$root/tools/macos/metal-bridge.sh" | sed '$d' > "$tmp/check.m"
cat >> "$tmp/check.m" <<'OBJC'
static int passed_on;
static int after(unsigned short key, NSEventModifierFlags flags)
{
    set_mouse_captured_main(1);
    [NSApp postEvent:[NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:0
                                       context:nil characters:@"x" charactersIgnoringModifiers:@"x" isARepeat:NO keyCode:key] atStart:NO];
    NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskKeyDown untilDate:[NSDate dateWithTimeIntervalSinceNow:1]
                                       inMode:NSDefaultRunLoopMode dequeue:YES];
    if (e.type == NSEventTypeKeyDown && e.keyCode == key) passed_on++;
    if (e) [NSApp sendEvent:e];
    int still = mouse_captured;
    set_mouse_captured_main(0);
    return still;
}
int main(void)
{ @autoreleasepool {
    [NSApplication sharedApplication];
    install_mouse_monitor_main();
    int with = esc_shows_mouse();
    int esc = after(53, 0), option = after(53, NSEventModifierFlagOption), other = after(0, 0);
    if (esc != !with || option || !other) {
        fprintf(stderr, "esc-mouse: setting %d: esc %d option %d other %d\n", with, esc, option, other);
        return 1;
    }
    // The pointer is given back. Then something else holds it: the mouse moves, the pointer does not.
    NSPoint middle = { NSMidX(NSScreen.mainScreen.frame), NSMidY(NSScreen.mainScreen.frame) };
    pointer_watch(5, 0, middle);
    int before = pointer_freed;
    pointer_watch(5, 0, middle); pointer_watch(5, 0, middle);
    int early = pointer_freed - before;
    pointer_watch(5, 0, middle);
    int held = pointer_freed - before;
    for (int i = 0; i < 20; i++) pointer_watch(5, 0, NSMakePoint(middle.x + 5 * i, middle.y));      // it moves
    for (int i = 0; i < 20; i++) pointer_watch(5, 0, NSMakePoint(NSMaxX(NSScreen.mainScreen.frame) - 1, middle.y)); // at the edge
    for (int i = 0; i < 20; i++) pointer_watch(0, 0, middle);                                       // the mouse lies still
    if (early || held != 1 || pointer_freed - before != 1) {
        fprintf(stderr, "esc-mouse: guard: early %d held %d in all %d\n", early, held, pointer_freed - before);
        return 1;
    }
    // Hidden twice, by the capture and by Wine: seen again once it is given back.
    set_mouse_captured_main(1);
    [NSCursor hide];
    set_mouse_captured_main(0);
    if (!pointer_visible()) { fprintf(stderr, "esc-mouse: the pointer stayed hidden\n"); return 1; }
    printf("esc-mouse: with the setting %s passed (%d of 3 keys passed on)\n", with ? "on" : "off", passed_on);
    return passed_on == 3 ? 0 : 1;
} }
OBJC
/usr/bin/clang -include "$tmp/out/winmac-family.h" -arch arm64 -mmacosx-version-min=15.0 -O1 -fobjc-arc -w -DWM_USB_AUDIO_TRIAL -framework IOKit \
    -iquote "$root/tools/metal/frame-replay" -iquote "$root/tools/metal/bridge" -I"$root/tools/metal/bridge" -I"$root" \
    "$root/tools/metal/bridge/dualsense.m" -x objective-c "$tmp/check.m" -framework CoreAudio -framework GameController \
    -framework CoreHaptics -framework Metal -framework MetalFX -framework QuartzCore -framework Foundation -framework AppKit -o "$tmp/check"
"$tmp/check"
WINMAC_ESC_MOUSE=1 "$tmp/check"

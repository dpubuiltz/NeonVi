// SPDX-License-Identifier: GPL-3.0-or-later
// How long a rendered frame takes from the title's present to the screen, the hold for the made frames before it included.
// The screen's own time (MTLDrawable.presentedTime) against the start of present(). With SILVEX_SHADER_STATUS=1 only:
// FPS_SAMPLE's delay_ms, the mean of a second, and the counter's.
#pragma once
static _Atomic uint64_t silvex_delay_sum, silvex_delay_count;
static _Atomic int silvex_delay_last; // ms, 0: not known

static BOOL silvex_delay_on(void)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("SILVEX_SHADER_STATUS"); on = e && !strcmp(e, "1"); }
    return on;
}

// Before `shown` is presented. `began`: now_ns() when the title handed the frame over.
static void silvex_delay_watch(id<MTLDrawable> shown, uint64_t began)
{
    if (!shown || !began || !silvex_delay_on()) return;
    [shown addPresentedHandler:^(id<MTLDrawable> d) {
        double at = d.presentedTime * 1e9 - (double)began; // presentedTime is 0 for a picture that was never on the screen
        if (d.presentedTime <= 0 || at <= 0 || at > 2e9) return;
        atomic_fetch_add(&silvex_delay_sum, (uint64_t)at);
        atomic_fetch_add(&silvex_delay_count, 1);
    }];
}

// The mean since the last call in ms, below 0 when nothing was shown.
static double silvex_delay_take(void)
{
    uint64_t n = atomic_exchange(&silvex_delay_count, 0), sum = atomic_exchange(&silvex_delay_sum, 0);
    double ms = n ? (double)sum / (double)n / 1e6 : -1;
    atomic_store(&silvex_delay_last, n ? (int)(ms + 0.5) : 0);
    return ms;
}

// WinMac by sahib453 and the WinMac contributors, https://github.com/sahib453/WinMac. GPL-3.0-or-later, credit required: see NOTICE.
//! macOS port (`SVX_SLEEP_DIRECT`; off in the code, the Mac launcher sets `1`): the title's `Sleep`
//! without Wine's yield.
//!
//! Wine's `NtDelayExecution` calls `sched_yield` before every sleep, and for
//! `Sleep(0)` does nothing else. On macOS a yield with every core busy
//! depresses the thread's priority for up to a scheduler quantum (10 ms),
//! real-time threads included. The title's mixer paces its 5.33 ms blocks
//! with `Sleep(2)` and its output thread calls `Sleep(0)` between the 10 ms
//! periods it writes: under CPU load those calls were measured
//! (`SVX_FRAME_WAITS=1`) at exactly 10.0 ms again and again, the mixer
//! fell from 187.5 to 155-176 blocks a second and the sound stuttered.
//!
//! With the switch a timed sleep is a wait with a time limit on an event
//! nobody sets (no yield on the way), and `Sleep(0)` on an audio thread
//! returns at once. `audio`: the title's audio threads only. `1`: timed
//! sleeps of every thread; `Sleep(0)` still only on audio threads, since
//! other threads spin on it and would hold a core.
//!
//! `SVX_SPIN_REST=<microseconds>` (off unless set; 50 to 1000; with `SVX_SLEEP_DIRECT=1` only): one of the
//! title's frame threads does spin. It asks some 450,000 times a second, 20 ms of a frame of 65, whether what it waits
//! for is there, and calls `Sleep(0)` in between. Each of those yields: that holds a third of a fast core for nothing,
//! whose heat a hot Mac takes from the clock of all of them, and with every core busy a yield puts the thread behind
//! all others for up to 10 ms, so it sees late that it can go on. With the switch the first [`FREE`] such calls in a
//! row return at once and each one after them is a wait of that many microseconds, without a yield. The audio threads
//! keep what they have.
#![allow(non_snake_case)]

use std::cell::Cell;
use std::sync::OnceLock;

use crate::{HleModule, hle_export};

/// The switch.
pub(crate) const SWITCH: &str = "SVX_SLEEP_DIRECT";

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum Mode {
    Off,
    Audio,
    All,
}

pub(crate) fn parse(value: Option<&str>) -> Mode {
    match value {
        Some("audio") => Mode::Audio,
        Some("1") | Some("all") => Mode::All,
        _ => Mode::Off,
    }
}

pub(crate) fn mode() -> Mode {
    static MODE: OnceLock<Mode> = OnceLock::new();
    *MODE.get_or_init(|| {
        let mode = parse(std::env::var(SWITCH).ok().as_deref());
        if mode != Mode::Off {
            tracing::info!(?mode, "{SWITCH}: the title's Sleep waits without Wine's yield");
        }
        mode
    })
}

pub(crate) fn on() -> bool {
    mode() != Mode::Off
}

thread_local! {
    static AUDIO: Cell<bool> = const { Cell::new(false) };
}

/// The calling thread mixes, decodes or writes the title's sound.
pub(crate) fn mark_audio_thread() {
    AUDIO.with(|a| a.set(true));
}

/// `Sleep(0)` calls in a row, each within [`IN_A_ROW`] of the end of the one before, that return at once.
const FREE: u32 = 16;
const IN_A_ROW: std::time::Duration = std::time::Duration::from_micros(200);

/// `SVX_SPIN_REST`, in microseconds; 0: off.
fn rest_us() -> u32 {
    static REST: OnceLock<u32> = OnceLock::new();
    *REST.get_or_init(|| {
        let us = parse_rest(std::env::var("SVX_SPIN_REST").ok().as_deref());
        if us != 0 {
            tracing::info!(us, "SVX_SPIN_REST: a thread of the title that spins on Sleep(0) rests between its looks");
        }
        us
    })
}

pub(crate) fn parse_rest(value: Option<&str>) -> u32 {
    match value.and_then(|v| v.trim().parse::<u32>().ok()) {
        None | Some(0) => 0,
        Some(us) => us.clamp(50, 1000),
    }
}

/// `SVX_SPIN_REST_TURNS=<seconds>`, for a test: the switch works and does not in turn, that long each.
#[cfg(windows)]
fn rest_now() -> u32 {
    use std::sync::atomic::{AtomicU64, Ordering::Relaxed};
    static TURNS: OnceLock<(u64, std::time::Instant)> = OnceLock::new();
    static TURN: AtomicU64 = AtomicU64::new(u64::MAX);
    let us = rest_us();
    if us == 0 {
        return 0;
    }
    let (seconds, start) = *TURNS.get_or_init(|| {
        let s = std::env::var("SVX_SPIN_REST_TURNS").ok().and_then(|v| v.trim().parse().ok()).unwrap_or(0);
        (s, std::time::Instant::now())
    });
    if seconds == 0 {
        return us;
    }
    let turn = start.elapsed().as_secs() / seconds;
    if TURN.swap(turn, Relaxed) != turn {
        tracing::info!(on = turn % 2 == 1, "SVX_SPIN_REST_TURNS");
    }
    if turn % 2 == 1 { us } else { 0 }
}

/// How many calls in a row this one makes, `since` the end of the one before it (`None`: the first), which was the
/// `row`th.
pub(crate) fn in_a_row(since: Option<std::time::Duration>, row: u32) -> u32 {
    if since.is_some_and(|d| d < IN_A_ROW) { row.saturating_add(1) } else { 0 }
}

/// A `Sleep(0)` with the switch on.
#[cfg(windows)]
fn spin(us: u32) {
    #[link(name = "ntdll")]
    unsafe extern "system" {
        fn NtWaitForSingleObject(handle: *mut std::ffi::c_void, alertable: u8, timeout: *const i64) -> i32;
    }
    thread_local! {
        static LAST: Cell<(Option<std::time::Instant>, u32)> = const { Cell::new((None, 0)) };
    }
    let (last, row) = LAST.with(Cell::get);
    let row = in_a_row(last.map(|t| t.elapsed()), row);
    let event = never();
    if row < FREE || event == 0 {
        std::hint::spin_loop();
    } else {
        // `WaitForSingleObject` counts in milliseconds, this in 100 ns; below zero: from now.
        let limit = -(i64::from(us) * 10);
        // SAFETY: a wait on our own live handle; the limit lives through the call.
        unsafe { NtWaitForSingleObject(event as _, 0, &limit) };
    }
    LAST.with(|l| l.set((Some(std::time::Instant::now()), row)));
}

/// An unnamed manual-reset event that nothing sets, kept for the life of the process; 0: none could be made.
#[cfg(windows)]
fn never() -> usize {
    use windows_sys::Win32::System::Threading::CreateEventW;
    static NEVER: OnceLock<usize> = OnceLock::new();
    // SAFETY: no name and no security attributes.
    *NEVER.get_or_init(|| unsafe { CreateEventW(std::ptr::null(), 1, 0, std::ptr::null()) } as usize)
}

/// What a `Sleep(ms)` on this thread does.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub(crate) enum Action {
    Host,
    Return,
    Wait,
}

pub(crate) fn action(mode: Mode, audio: bool, ms: u32) -> Action {
    match (mode, audio, ms) {
        (Mode::Off, ..) | (Mode::Audio, false, _) | (Mode::All, false, 0) => Action::Host,
        // INFINITE: a thread parking itself for good.
        (_, _, u32::MAX) => Action::Host,
        (_, true, 0) => Action::Return,
        _ => Action::Wait,
    }
}

/// `Sleep(ms)` for the title: the host's, or the one without the yield.
#[cfg(windows)]
pub(crate) fn sleep(ms: u32) {
    use windows_sys::Win32::System::Threading::{Sleep, WaitForSingleObject};
    match action(mode(), AUDIO.with(Cell::get), ms) {
        Action::Host if ms == 0 && mode() == Mode::All && rest_now() != 0 => spin(rest_us()),
        // SAFETY: the title's call, passed on.
        Action::Host => unsafe { Sleep(ms) },
        Action::Return => std::hint::spin_loop(),
        Action::Wait => {
            let event = never();
            if event == 0 {
                // SAFETY: as above.
                unsafe { Sleep(ms) }
            } else {
                // SAFETY: a wait on our own live handle; it ends at the time limit.
                unsafe { WaitForSingleObject(event as _, ms) };
            }
        }
    }
}

#[cfg(windows)]
extern "system" fn Sleep(ms: u32) {
    sleep(ms);
}

/// The same with the place that called (`SVX_TASK_YIELDS`): the return
/// address is on the stack only here, before any frame of ours.
#[cfg(all(windows, target_arch = "x86_64"))]
mod placed {
    #[unsafe(naked)]
    pub(super) extern "system" fn Sleep(_ms: u32) {
        core::arch::naked_asm!("mov rdx, [rsp]", "jmp {from}", from = sym sleep_from)
    }

    extern "system" fn sleep_from(ms: u32, caller: usize) {
        if ms != 0 || !super::super::task_yields::leave_out(caller) {
            super::sleep(ms);
        }
    }
}

#[cfg(windows)]
pub(crate) fn module() -> HleModule {
    #[cfg(target_arch = "x86_64")]
    if super::task_yields::on() {
        return HleModule {
            name: "sleep_direct",
            dlls: &["kernel32.dll", "kernelbase.dll", "api-ms-win-core-synch-*"],
            exports: vec![{
                use placed::Sleep;
                hle_export!(Sleep)
            }],
        };
    }
    HleModule {
        name: "sleep_direct",
        dlls: &["kernel32.dll", "kernelbase.dll", "api-ms-win-core-synch-*"],
        exports: vec![hle_export!(Sleep)],
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn switch_values() {
        assert_eq!(parse(None), Mode::Off);
        assert_eq!(parse(Some("0")), Mode::Off);
        assert_eq!(parse(Some("audio")), Mode::Audio);
        assert_eq!(parse(Some("1")), Mode::All);
    }

    #[test]
    fn a_spinning_thread_rests() {
        assert_eq!([None, Some("0"), Some("x"), Some("10"), Some("200"), Some("9999")].map(parse_rest), [0, 0, 0, 50, 200, 1000]);
        let (near, far) = (std::time::Duration::from_micros(2), std::time::Duration::from_millis(5));
        assert_eq!(in_a_row(None, 9), 0);
        assert_eq!(in_a_row(Some(near), 9), 10);
        assert_eq!(in_a_row(Some(far), 9), 0);
    }

    #[test]
    fn only_asked_for_sleeps_change() {
        for ms in [0, 1, 2, 10, u32::MAX] {
            assert_eq!(action(Mode::Off, true, ms), Action::Host);
            assert_eq!(action(Mode::Audio, false, ms), Action::Host);
        }
        assert_eq!(action(Mode::Audio, true, 0), Action::Return);
        assert_eq!(action(Mode::Audio, true, 2), Action::Wait);
        assert_eq!(action(Mode::All, false, 2), Action::Wait);
        // Other threads spin on Sleep(0): it stays the host's yield.
        assert_eq!(action(Mode::All, false, 0), Action::Host);
        assert_eq!(action(Mode::All, true, 0), Action::Return);
        assert_eq!(action(Mode::All, true, u32::MAX), Action::Host);
        assert_eq!(action(Mode::All, false, u32::MAX), Action::Host);
    }
}

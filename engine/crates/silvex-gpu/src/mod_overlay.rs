//! What a mod draws over the picture (ViceHook's menus and those drawn
//! through it): the four C functions it looks for on the program,
//! `silvex_overlay_register`, `_create_texture`, `_destroy_texture` and
//! `_submit`, as the Silvex-flash fork has them. `apps/silvex/exports.def`
//! exports them.
//!
//! A registered call is made on the presenting thread ahead of each present,
//! under its lock, with the drawable's size. What it submits stays until it
//! submits again. ViceHook hands over its whole picture as one texture
//! under one rectangle, so that is what is drawn here: one textured, upright
//! rectangle a registered call (the first of a list; the log says once when
//! a list had more). The bridge blends it over the picture (entry 18, places
//! 3 and up), on interpolated frames too.

use std::collections::HashMap;
use std::ffi::c_void;
use std::sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};

/// `tick(user, hwnd, width, height)`; the window is not given (null).
pub(crate) type Tick = unsafe extern "C" fn(*mut c_void, *mut c_void, u32, u32);

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Vertex {
    x: f32,
    y: f32,
    u: f32,
    v: f32,
    rgba: u32,
}

#[repr(C)]
#[derive(Clone, Copy)]
pub struct Command {
    clip: [f32; 4],
    texture: u64,
    elems: u32,
    index_offset: u32,
    vertex_offset: i32,
    pad: u32,
}

const _: () = assert!(size_of::<Vertex>() == 20 && size_of::<Command>() == 40);

/// Calls that can be registered, each with a rectangle of its own.
pub(crate) const LAYERS: usize = 4;
/// The bridge's first place for them; those before are the layer's panels.
pub(crate) const FIRST_PLACE: u64 = 3;
const LARGEST: u32 = 8192;

struct Picture {
    width: u32,
    height: u32,
    /// BGRA8, straight alpha, no space between the rows.
    pixels: Vec<u8>,
}

/// A rectangle in the drawable's pixels (left, top, width, height) and the picture stretched over it.
#[derive(Clone)]
struct Shown {
    texture: u64,
    picture: Arc<Picture>,
    rect: [f32; 4],
}

#[derive(Default)]
struct Layer {
    tick: Option<(Tick, usize)>,
    shown: Option<Shown>,
    changed: bool,
}

static LAYER: Mutex<[Layer; LAYERS]> =
    Mutex::new([const { Layer { tick: None, shown: None, changed: false } }; LAYERS]);
static TEXTURES: Mutex<Option<HashMap<u64, Arc<Picture>>>> = Mutex::new(None);
static NEXT: AtomicU64 = AtomicU64::new(1);
/// The layer whose call is running: a submit does not say whose it is.
static CURRENT: AtomicUsize = AtomicUsize::new(0);
static ANY: AtomicBool = AtomicBool::new(false);

fn layers() -> MutexGuard<'static, [Layer; LAYERS]> {
    LAYER.lock().unwrap_or_else(|e| e.into_inner())
}

fn native_metal() -> bool {
    std::env::var("SVX_GPU").is_ok_and(|v| v.eq_ignore_ascii_case("metal"))
}

fn register(tick: Tick, user: *mut c_void) -> bool {
    let mut all = layers();
    let known = all.iter().position(|l| l.tick.is_some_and(|(t, u)| t as usize == tick as usize && u == user as usize));
    let Some(at) = known.or_else(|| all.iter().position(|l| l.tick.is_none())) else { return false };
    all[at].tick = Some((tick, user as usize));
    ANY.store(true, Ordering::Release);
    tracing::info!(layer = at, "mods: an overlay is registered");
    true
}

/// 1: `tick` is called before each present from now on. 0: not drawing with Metal, or no place left.
///
/// # Safety
/// `tick` stays callable, with `user`, for the rest of the run.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn silvex_overlay_register(tick: Option<Tick>, user: *mut c_void) -> i32 {
    let Some(tick) = tick else { return 0 };
    i32::from(native_metal() && register(tick, user))
}

/// Rows of RGBA8, straight alpha, as the BGRA8 the bridge takes.
fn picture_of(width: u32, height: u32, rgba: &[u8]) -> Picture {
    let mut pixels = rgba.to_vec();
    for p in pixels.chunks_exact_mut(4) {
        p.swap(0, 2);
    }
    Picture { width, height, pixels }
}

/// A texture of `width` x `height` RGBA8 texels with straight alpha; 0 when it cannot be one.
///
/// # Safety
/// `rgba` has `width * height * 4` bytes to read.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn silvex_overlay_create_texture(width: u32, height: u32, rgba: *const u8) -> u64 {
    if rgba.is_null() || width == 0 || height == 0 || width > LARGEST || height > LARGEST {
        return 0;
    }
    // SAFETY: the caller's promise.
    let from = unsafe { std::slice::from_raw_parts(rgba, width as usize * height as usize * 4) };
    let picture = Arc::new(picture_of(width, height, from));
    let id = NEXT.fetch_add(1, Ordering::Relaxed);
    TEXTURES.lock().unwrap_or_else(|e| e.into_inner()).get_or_insert_default().insert(id, picture);
    id
}

/// Forgets a texture. One still shown stays until the next submit.
#[unsafe(no_mangle)]
pub extern "C" fn silvex_overlay_destroy_texture(id: u64) {
    if let Some(all) = TEXTURES.lock().unwrap_or_else(|e| e.into_inner()).as_mut() {
        all.remove(&id);
    }
}

/// The upright rectangle a list's first command covers and its texture; `None` for a list that shows nothing.
fn first_rect(vertices: &[Vertex], indices: &[u16], commands: &[Command]) -> Option<(u64, [f32; 4])> {
    let c = commands.iter().find(|c| c.elems >= 3 && c.texture != 0)?;
    let first = c.index_offset as usize;
    let used = indices.get(first..first.checked_add(c.elems as usize)?)?;
    let (mut low, mut high) = ([f32::MAX; 2], [f32::MIN; 2]);
    for &i in used {
        let v = vertices.get(usize::try_from(i64::from(c.vertex_offset) + i64::from(i)).ok()?)?;
        if !v.x.is_finite() || !v.y.is_finite() {
            return None;
        }
        low = [low[0].min(v.x), low[1].min(v.y)];
        high = [high[0].max(v.x), high[1].max(v.y)];
    }
    let rect = [low[0], low[1], high[0] - low[0], high[1] - low[1]];
    (rect[2] > 0.0 && rect[3] > 0.0).then_some((c.texture, rect))
}

/// What the registered call shows from the next present on; nothing with no commands.
///
/// # Safety
/// Each pointer has as many elements to read as the count after it says.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn silvex_overlay_submit(
    _width: f32,
    _height: f32,
    vertices: *const Vertex,
    vertex_count: u32,
    indices: *const u16,
    index_count: u32,
    commands: *const Command,
    command_count: u32,
) {
    let nothing = vertices.is_null() || indices.is_null() || commands.is_null();
    let shown = if nothing || command_count == 0 {
        None
    } else {
        // SAFETY: the caller's promise.
        let (v, i, c) = unsafe {
            (
                std::slice::from_raw_parts(vertices, vertex_count as usize),
                std::slice::from_raw_parts(indices, index_count as usize),
                std::slice::from_raw_parts(commands, command_count as usize),
            )
        };
        if command_count > 1 || index_count > 6 {
            static SAID: AtomicBool = AtomicBool::new(false);
            if !SAID.swap(true, Ordering::Relaxed) {
                tracing::warn!(command_count, index_count, "mods: an overlay of more than one rectangle; its first is drawn");
            }
        }
        first_rect(v, i, c).and_then(|(texture, rect)| {
            let all = TEXTURES.lock().unwrap_or_else(|e| e.into_inner());
            let picture = all.as_ref()?.get(&texture)?.clone();
            Some(Shown { texture, picture, rect })
        })
    };
    let at = CURRENT.load(Ordering::Acquire).min(LAYERS - 1);
    let mut all = layers();
    let same = match (&all[at].shown, &shown) {
        (None, None) => true,
        (Some(a), Some(b)) => a.texture == b.texture && a.rect == b.rect,
        _ => false,
    };
    if !same {
        all[at].shown = shown;
        all[at].changed = true;
    }
}

/// What the bridge is to be told about one place.
pub(crate) struct Change {
    pub(crate) place: u64,
    pub(crate) picture: Option<ChangePicture>,
}

pub(crate) struct ChangePicture {
    pub(crate) width: u32,
    pub(crate) height: u32,
    pub(crate) rect: [f32; 4],
    whole: Arc<Picture>,
}

impl ChangePicture {
    pub(crate) fn pixels(&self) -> &[u8] {
        &self.whole.pixels
    }
}

/// Makes the registered calls for a drawable of `size` and returns what changed. On the presenting thread.
pub(crate) fn tick(size: (u64, u64)) -> Vec<Change> {
    if !ANY.load(Ordering::Acquire) || size.0 == 0 || size.1 == 0 {
        return Vec::new();
    }
    for at in 0..LAYERS {
        // Not held over the call, which submits.
        let Some((tick, user)) = layers()[at].tick else { continue };
        CURRENT.store(at, Ordering::Release);
        // SAFETY: registered as callable for the rest of the run.
        unsafe { tick(user as *mut c_void, std::ptr::null_mut(), size.0 as u32, size.1 as u32) };
    }
    CURRENT.store(0, Ordering::Release);
    let mut out = Vec::new();
    for (at, layer) in layers().iter_mut().enumerate() {
        if std::mem::take(&mut layer.changed) {
            let picture = layer.shown.as_ref().map(|s| ChangePicture {
                width: s.picture.width,
                height: s.picture.height,
                rect: s.rect,
                whole: s.picture.clone(),
            });
            out.push(Change { place: FIRST_PLACE + at as u64, picture });
        }
    }
    out
}

/// The same under the names plugins know from WinMac, where these came from: ViceHook looks for them and else puts a window
/// of its own over the game.
pub mod earlier_names {
    use super::*;
    /// # Safety
    /// As [`super::silvex_overlay_register`].
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn winmac_overlay_register(tick: Option<Tick>, user: *mut c_void) -> i32 {
        // SAFETY: the caller keeps what the other name asks for.
        unsafe { super::silvex_overlay_register(tick, user) }
    }
    /// # Safety
    /// As [`super::silvex_overlay_create_texture`].
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn winmac_overlay_create_texture(width: u32, height: u32, rgba: *const u8) -> u64 {
        // SAFETY: the caller keeps what the other name asks for.
        unsafe { super::silvex_overlay_create_texture(width, height, rgba) }
    }
    #[unsafe(no_mangle)]
    pub extern "C" fn winmac_overlay_destroy_texture(id: u64) {
        super::silvex_overlay_destroy_texture(id)
    }
    /// # Safety
    /// As [`super::silvex_overlay_submit`].
    #[unsafe(no_mangle)]
    pub unsafe extern "C" fn winmac_overlay_submit(width: f32, height: f32, vertices: *const Vertex, vertex_count: u32, indices: *const u16, index_count: u32, commands: *const Command, command_count: u32) {
        // SAFETY: the caller keeps what the other name asks for.
        unsafe { super::silvex_overlay_submit(width, height, vertices, vertex_count, indices, index_count, commands, command_count) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn quad(x0: f32, y0: f32, x1: f32, y1: f32) -> [Vertex; 4] {
        let v = |x, y, u, v| Vertex { x, y, u, v, rgba: !0 };
        [v(x0, y0, 0.0, 0.0), v(x1, y0, 1.0, 0.0), v(x1, y1, 1.0, 1.0), v(x0, y1, 0.0, 1.0)]
    }

    fn command(texture: u64, elems: u32) -> Command {
        Command { clip: [0.0, 0.0, 1920.0, 1080.0], texture, elems, index_offset: 0, vertex_offset: 0, pad: 0 }
    }

    #[test]
    fn a_quad_is_its_rectangle() {
        let got = first_rect(&quad(10.0, 20.0, 110.0, 70.0), &[0, 1, 2, 0, 2, 3], &[command(7, 6)]);
        assert_eq!(got, Some((7, [10.0, 20.0, 100.0, 50.0])));
    }

    #[test]
    fn a_list_out_of_its_bounds_shows_nothing() {
        assert_eq!(first_rect(&quad(0.0, 0.0, 1.0, 1.0), &[0, 1, 9, 0, 2, 3], &[command(7, 6)]), None);
        assert_eq!(first_rect(&quad(0.0, 0.0, 1.0, 1.0), &[0, 1, 2], &[command(7, 6)]), None);
        assert_eq!(first_rect(&quad(0.0, 0.0, 1.0, 1.0), &[0, 1, 2, 0, 2, 3], &[command(0, 6)]), None);
    }

    #[test]
    fn red_and_blue_change_places() {
        assert_eq!(picture_of(1, 1, &[1, 2, 3, 4]).pixels, [3, 2, 1, 4]);
    }

    unsafe extern "C" fn draws(_: *mut c_void, _: *mut c_void, w: u32, h: u32) {
        // SAFETY: the arrays live through the calls.
        unsafe {
            let t = silvex_overlay_create_texture(2, 1, [9u8; 8].as_ptr());
            let (v, c) = (quad(0.0, 0.0, w as f32, h as f32), command(t, 6));
            silvex_overlay_submit(w as f32, h as f32, v.as_ptr(), 4, [0u16, 1, 2, 0, 2, 3].as_ptr(), 6, &c, 1);
            silvex_overlay_destroy_texture(t);
        }
    }

    #[test]
    fn what_a_call_submits_reaches_the_bridge() {
        assert!(tick((64, 32)).is_empty());
        assert!(register(draws, std::ptr::null_mut()));
        assert!(tick((0, 0)).is_empty());
        let got = tick((64, 32));
        assert_eq!((got.len(), got[0].place), (1, FIRST_PLACE));
        let p = got[0].picture.as_ref().unwrap();
        assert_eq!((p.width, p.height, p.rect, p.pixels().len()), (2, 1, [0.0, 0.0, 64.0, 32.0], 8));
    }
}

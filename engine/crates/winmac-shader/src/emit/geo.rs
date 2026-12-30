//! Mesh programs as compute (`WINMAC_MESH_COMPUTE=1`; Apple7/8 GPUs).
//!
//! M1 and M2 have no mesh shading hardware: the driver emulates every mesh
//! draw with about 4 us of fixed cost, drawn or empty. Here a mesh program is
//! emitted a second time as a compute program whose lanes store their vertex
//! and primitive in a buffer, together with a vertex program that fetches
//! them, so a pass's meshes run as one batch of concurrent dispatches and are
//! drawn by ordinary vertex draws.
//!
//! A thread group's block, `group_bytes` long, holds `max_vertices` vertices
//! (`vertex_bytes` each: the outputs in signature order, 4 bytes a
//! component), then `max_primitives` primitives (`prim_bytes` each: three
//! vertex indices of 8 bits, then the per-primitive outputs). A draw's blocks start at
//! the byte offset in the first dword of its record.
//!
//! The indexed form (`WINMAC_MESH_COMPUTE_INDEXED=1`) is for programs whose
//! console signature has no per-primitive output: a draw holds the indices of
//! all its groups (three dwords a primitive), then the vertices of all its groups, whose byte offset is the
//! record's second dword, and is drawn indexed. A vertex that triangles share
//! can then be shaded once. The choice is made on the signature as it is in
//! the program, not as pruned for a pixel shader, so a depth pass and a
//! colour pass with the same program always take the same form.
//!
//! In planes (`WINMAC_MESH_COMPUTE_PLANES=1`, indexed form only) a group's
//! vertices are stored element by element: the first element of all its
//! vertices, then the second, and so on. The lanes of a wave then write side
//! by side instead of a vertex apart, which the GPU does several times as
//! fast. Values are the same.
//!
//! The switches are read once, here, and not in `winmac-gpu`'s
//! `shader_cache.rs`, whose text is part of every translation's key. A mesh
//! program's translation is keyed by [`forms_key`]; other programs' keys do
//! not change (`shader_replace::cache_key`).
//!
//! The programs travel in the mesh container: part `GEOC` is the compute
//! container, which itself has `GEOV` (the vertex container) and `GEOI`
//! ([`Info`]).

use std::cell::Cell;
use std::sync::OnceLock;
use std::sync::atomic::{AtomicBool, Ordering};

use super::bitcode::{Attr, Bin, Term, V};
use super::container::SigElement;
use super::shader::{Mesh, Shader};
use crate::dxbc::{Container, FourCC};

/// The blocks: `u` in the compute program, `t` in the vertex program.
pub const GEO_BLOCKS: u32 = 9;
/// The draw's record, `t`.
pub const GEO_RECORD: u32 = 10;

static ON: AtomicBool = AtomicBool::new(false);
thread_local!(static MODE: Cell<bool> = const { Cell::new(false) });

/// Turns the second emission on for every translation from here on.
pub fn set_mesh_compute(on: bool) {
    ON.store(on, Ordering::Relaxed);
}
pub fn mesh_compute() -> bool {
    ON.load(Ordering::Relaxed)
}
/// The compute form's switches (see above), read once.
#[derive(Clone, Copy)]
struct Forms {
    indexed: bool,
    planes: bool,
    fast: u32,
    clean: bool,
}
fn forms() -> Forms {
    static FORMS: OnceLock<Forms> = OnceLock::new();
    *FORMS.get_or_init(|| {
        let one = |name: &str| std::env::var(name).is_ok_and(|v| v.trim() == "1");
        let indexed = one("WINMAC_MESH_COMPUTE_INDEXED");
        Forms {
            indexed,
            planes: indexed && one("WINMAC_MESH_COMPUTE_PLANES"),
            fast: std::env::var("WINMAC_MESH_COMPUTE_FAST").ok().and_then(|v| v.trim().parse().ok()).unwrap_or(0) & 2,
            clean: one("WINMAC_MESH_COMPUTE_CLEAN"),
        }
    })
}
/// What a mesh program's translation is keyed by besides the translator's
/// key; `None` with every switch off (or no compute form at all), when the
/// translation is the one it was without them.
pub fn forms_key() -> Option<[u8; 32]> {
    let f = forms();
    if !mesh_compute() || !(f.indexed || f.fast != 0 || f.clean) {
        return None;
    }
    let mut key = *b"mesh compute forms 1            ";
    key[24] = u8::from(f.indexed);
    key[25] = u8::from(f.planes);
    key[26] = f.fast as u8;
    key[27] = u8::from(f.clean);
    Some(key)
}
/// Programs without per-primitive outputs take the indexed form.
pub(super) fn indexed() -> bool {
    forms().indexed
}
/// Whether the program being lowered may take the shortcut `bit`, as the
/// mesh form does (`WINMAC_MESH_COMPUTE_FAST`: 2, legacy products without
/// the zero test, but never fused). Not `dxil_fast_math`: positions must have
/// the same bits in every program.
pub(super) fn allows(bit: u32) -> bool {
    !lowering_compute() || forms().fast & bit != 0
}
/// Whether the program being lowered on this thread is the compute form.
pub(super) fn lowering_compute() -> bool {
    MODE.with(Cell::get)
}
pub(super) fn as_compute<T>(f: impl FnOnce() -> T) -> T {
    struct Reset;
    impl Drop for Reset {
        fn drop(&mut self) {
            MODE.with(|m| m.set(false));
        }
    }
    MODE.with(|m| m.set(true));
    let _reset = Reset;
    // `WINMAC_MESH_COMPUTE_CLEAN=1`: every exact clean-up pass for this form
    // (`bitcode::opt`), whatever the run gives the other programs.
    let _clean = forms().clean.then(|| super::shader::CleanScope::new(super::bitcode::opt::ALL));
    f()
}

/// Sizes of a mesh program's blocks.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct Info {
    pub threads: u32,
    pub max_vertices: u32,
    pub max_primitives: u32,
    pub vertex_bytes: u32,
    pub prim_bytes: u32,
    pub group_bytes: u32,
    pub indexed: bool,
    /// Vertices element by element.
    pub planes: bool,
}

impl Info {
    fn of(outputs: &[SigElement], prims: &[SigElement], mesh: Mesh, threads: u32, indexed: bool) -> Info {
        let size = |e: &[SigElement]| e.iter().map(|e| 4 * u32::from(e.cols)).sum::<u32>();
        debug_assert!(!indexed || prims.is_empty());
        let (vertex_bytes, prim_bytes) = (size(outputs), if indexed { 12 } else { 4 + size(prims) });
        // A lane writes its own vertex and its own primitive and no other
        // (`lower::mesh`), so those past the thread count are never written.
        let written = |most: u32| if indexed { most.min(threads) } else { most };
        let (max_vertices, max_primitives) = (written(mesh.max_vertices), written(mesh.max_primitives));
        Info {
            threads,
            max_vertices,
            max_primitives,
            vertex_bytes,
            prim_bytes,
            group_bytes: max_vertices * vertex_bytes + max_primitives * prim_bytes,
            indexed,
            planes: indexed && forms().planes,
        }
    }
    /// The sizes; the indexed form's flags in a word more.
    pub fn to_bytes(self) -> Vec<u8> {
        [self.threads, self.max_vertices, self.max_primitives, self.vertex_bytes, self.prim_bytes, self.group_bytes]
            .into_iter()
            .chain(self.indexed.then_some(1 | u32::from(self.planes) << 1))
            .flat_map(u32::to_le_bytes)
            .collect()
    }
}

/// What the stores of the compute form need, made in the entry block.
pub(crate) struct State {
    blocks: V,
    /// Where the group's block starts; indexed: its indices.
    group: V,
    /// Where its vertices start (the same when not indexed), and the number
    /// in the draw of the first of them.
    vertices: V,
    first: V,
    info: Info,
}

/// Byte offset of element `id` in its vertex or primitive.
fn offset(elements: &[SigElement], id: usize) -> u32 {
    elements[..id].iter().map(|e| 4 * u32::from(e.cols)).sum()
}

impl Shader {
    /// The compute form of a mesh output operation.
    pub(super) fn geo_op(&mut self, block: usize, opcode: u32, args: &[V]) -> V {
        let none = self.m.i32(0);
        if opcode == 168 {
            // setMeshOutputCounts: once, in the entry block, before any store.
            let (mesh, threads) = (self.mesh.expect("mesh"), self.threads.expect("mesh")[0]);
            let info = Info::of(&self.outputs, &self.prims, mesh, threads, self.geo_indexed);
            let record = self.geo_handle(GEO_RECORD, false);
            let blocks = self.geo_handle(GEO_BLOCKS, true);
            let words = self.geo_load(block, record, none, if info.indexed { 2 } else { 1 }, false);
            let i32t = self.t.i32;
            let id = self.op(block, "groupId.i32", Attr::ReadNone, i32t, 94, &[none]);
            let size = self.m.i32(if info.indexed { info.max_primitives * info.prim_bytes } else { info.group_bytes });
            let at = self.m.bin(block, Bin::Mul, id, size);
            let group = self.m.bin(block, Bin::Add, words[0], at);
            let (vertices, first) = if info.indexed {
                let (most, bytes) = (self.m.i32(info.max_vertices), self.m.i32(info.vertex_bytes));
                let first = self.m.bin(block, Bin::Mul, id, most);
                let at = self.m.bin(block, Bin::Mul, first, bytes);
                (self.m.bin(block, Bin::Add, words[1], at), first)
            } else {
                (group, none)
            };
            self.geo = Some(State { blocks, group, vertices, first, info });
            return none;
        }
        let State { blocks, group, vertices, first, info } = *self.geo.as_ref().expect("counts are set first");
        let prims_at = info.max_vertices * info.vertex_bytes;
        // Constant byte offset, item index, item size, values.
        let (at, index, size, values) = match opcode {
            169 if info.indexed => {
                // A culled primitive's equal corners stay equal: no area.
                let corners = args[1..4].iter().map(|&a| self.m.bin(block, Bin::Add, first, a)).collect();
                (0, args[0], info.prim_bytes, corners)
            }
            169 => {
                let (k8, k16) = (self.m.i32(8), self.m.i32(16));
                let b = self.m.bin(block, Bin::Shl, args[2], k8);
                let c = self.m.bin(block, Bin::Shl, args[3], k16);
                let x = self.m.bin(block, Bin::Or, args[1], b);
                let x = self.m.bin(block, Bin::Or, x, c);
                (prims_at, args[0], info.prim_bytes, vec![x])
            }
            _ => {
                let id = self.m.int_value(args[0]).expect("a constant element") as usize;
                let col = self.m.int_value(args[2]).expect("a constant column") as u32;
                let (start, size) = if opcode == 171 && info.planes {
                    (offset(&self.outputs, id) * info.max_vertices, 4 * u32::from(self.outputs[id].cols))
                } else if opcode == 171 {
                    (offset(&self.outputs, id), info.vertex_bytes)
                } else {
                    (prims_at + 4 + offset(&self.prims, id), info.prim_bytes)
                };
                (start + 4 * col, args[4], size, vec![args[3]])
            }
        };
        let (at, size) = (self.m.i32(at), self.m.i32(size));
        let item = self.m.bin(block, Bin::Mul, index, size);
        let start = if opcode == 171 { vertices } else { group };
        let item = self.m.bin(block, Bin::Add, start, item);
        let address = self.m.bin(block, Bin::Add, item, at);
        let ty = self.m.type_of(values[0]);
        let suffix = if ty == self.t.f32 { ".f32" } else { ".i32" };
        let (undef, rest) = (self.m.undef(self.t.i32), self.m.undef(ty));
        let (mask, align) = (self.m.i8((1 << values.len()) - 1), self.m.i32(4));
        let mut a = vec![blocks, address, undef];
        a.extend((0..4).map(|k| values.get(k).copied().unwrap_or(rest)));
        a.extend([mask, align]);
        let void = self.t.void;
        self.op(block, &format!("rawBufferStore{suffix}"), Attr::NoUnwind, void, 140, &a);
        none
    }

    /// `n` dwords at byte `at`.
    fn geo_load(&mut self, block: usize, handle: V, at: V, n: u32, float: bool) -> Vec<V> {
        let (undef, mask, align) = (self.m.undef(self.t.i32), self.m.i8((1 << n) - 1), self.m.i32(4));
        let (name, ty) = if float { ("rawBufferLoad.f32", self.t.res_ret) } else { ("rawBufferLoad.i32", self.t.res_ret_i32) };
        let r = self.op(block, name, Attr::ReadOnly, ty, 139, &[handle, at, undef, mask, align]);
        (0..n).map(|k| self.m.extract(block, r, k)).collect()
    }

    /// The finished compute container, with the vertex program that draws
    /// what it stores.
    pub(super) fn finish_geo(mut self) -> Vec<u8> {
        self.mesh = None;
        let (outputs, prims) = (std::mem::take(&mut self.outputs), std::mem::take(&mut self.prims));
        let info = self.geo.as_ref().map(|g| g.info);
        if info.is_some_and(|i| i.max_vertices > 256)
            || outputs.iter().chain(&prims).any(|e| !matches!(e.kind, 0 | 3..=7))
        {
            return self.finish(); // no vertex program: not bound
        }
        let compute = self.finish();
        let Some(info) = info else { return compute };
        let vertex = vertex_program(outputs, prims, info);
        with_parts(&compute, &[(b"GEOV", &vertex), (b"GEOI", &info.to_bytes())]).unwrap_or(compute)
    }
}

/// The vertex program: corner `SV_VertexID % 3` of triangle
/// `SV_VertexID / 3`. No index buffer, as the per-primitive outputs are
/// ordinary constant ones here and corners share no vertex. Indexed:
/// `SV_VertexID` is the vertex's number in the draw.
fn vertex_program(mut outputs: Vec<SigElement>, mut prims: Vec<SigElement>, info: Info) -> Vec<u8> {
    let mut s = Shader::new(false);
    let b = s.entry;
    let blocks = s.geo_handle(GEO_BLOCKS, false);
    let record = s.geo_handle(GEO_RECORD, false);
    let (zero, col, i32t) = (s.m.i32(0), s.m.i8(0), s.t.i32);
    let undef = s.m.undef(i32t);
    let id = s.op(b, "loadInput.i32", Attr::ReadNone, i32t, 4, &[zero, zero, col, undef]);
    let scaled = |s: &mut Shader, x: V, by: u32, plus: V| {
        let k = s.m.i32(by);
        let x = s.m.bin(b, Bin::Mul, x, k);
        s.m.bin(b, Bin::Add, plus, x)
    };
    // In planes: the vertex's number in its group.
    let mut lane = zero;
    let (vertex, prim) = if info.planes {
        let vertices = s.geo_load(b, record, zero, 2, false)[1];
        let most = s.m.i32(info.max_vertices);
        let group = s.m.bin(b, Bin::UDiv, id, most);
        lane = s.m.bin(b, Bin::URem, id, most);
        (scaled(&mut s, group, info.max_vertices * info.vertex_bytes, vertices), zero)
    } else if info.indexed {
        let vertices = s.geo_load(b, record, zero, 2, false)[1];
        (scaled(&mut s, id, info.vertex_bytes, vertices), zero)
    } else {
        let base = s.geo_load(b, record, zero, 1, false)[0];
        let (three, eight, low) = (s.m.i32(3), s.m.i32(8), s.m.i32(0xFF));
        let (triangle, corner) = (s.m.bin(b, Bin::UDiv, id, three), s.m.bin(b, Bin::URem, id, three));
        let most = s.m.i32(info.max_primitives);
        let (group, prim) = (s.m.bin(b, Bin::UDiv, triangle, most), s.m.bin(b, Bin::URem, triangle, most));
        let group = scaled(&mut s, group, info.group_bytes, base);
        let prims_at = s.m.i32(info.max_vertices * info.vertex_bytes);
        let prims_at = s.m.bin(b, Bin::Add, group, prims_at);
        let prim = scaled(&mut s, prim, info.prim_bytes, prims_at);
        let corner = s.m.bin(b, Bin::Mul, corner, eight);
        let indices = s.geo_load(b, blocks, prim, 1, false)[0];
        let index = s.m.bin(b, Bin::LShr, indices, corner);
        let index = s.m.bin(b, Bin::And, index, low);
        let vertex = scaled(&mut s, index, info.vertex_bytes, group);
        (vertex, prim)
    };
    let mut n = 0u32;
    for (elements, at, start) in [(&outputs, vertex, 0), (&prims, prim, 4)] {
        for (id, e) in elements.iter().enumerate() {
            let at = if info.planes {
                let k = s.m.i32(offset(elements, id) * info.max_vertices);
                let plane = s.m.bin(b, Bin::Add, at, k);
                scaled(&mut s, lane, 4 * u32::from(e.cols), plane)
            } else {
                let k = s.m.i32(start + offset(elements, id));
                s.m.bin(b, Bin::Add, at, k)
            };
            let float = e.comp == 9;
            let values = s.geo_load(b, blocks, at, u32::from(e.cols), float);
            for (c, v) in values.into_iter().enumerate() {
                let args = [s.m.i32(n), zero, s.m.i8(c as u8), v];
                let (name, void) = (if float { "storeOutput.f32" } else { "storeOutput.i32" }, s.t.void);
                s.op(b, name, Attr::NoUnwind, void, 5, &args);
            }
            n += 1;
        }
    }
    s.m.terminate(b, Term::Ret);
    let after = outputs.iter().filter_map(|e| e.row).max().map_or(0, |r| r + 1);
    for e in &mut prims {
        e.row = e.row.map(|r| r + after);
        e.interp = 1;
    }
    outputs.append(&mut prims);
    for e in &mut outputs {
        e.usage = (1 << e.cols) - 1;
    }
    s.inputs = vec![SigElement {
        name: "SV_VertexID".into(),
        index: 0,
        kind: 1,
        comp: 5,
        interp: 0,
        row: Some(0),
        col: 0,
        cols: 1,
        usage: 1,
        half: false,
    }];
    s.outputs = outputs;
    s.finish()
}

/// `container` with `extra` parts added.
pub fn with_parts(container: &[u8], extra: &[(&[u8; 4], &[u8])]) -> Option<Vec<u8>> {
    let c = Container::parse(container).ok()?;
    let mut parts: Vec<(&[u8; 4], &[u8])> = c.parts.iter().map(|p| (&p.fourcc.0, p.data)).collect();
    parts.extend(extra);
    Some(super::container::build(&parts))
}

/// The compute container, the vertex container and the block sizes a mesh
/// container carries.
pub fn mesh_compute_parts(mesh: &[u8]) -> Option<(&[u8], &[u8], &[u8])> {
    let part = |c: &[u8], id: &[u8; 4]| -> Option<(usize, usize)> {
        let c0 = c.as_ptr() as usize;
        let p = Container::parse(c).ok()?;
        let d = p.part(FourCC(*id))?.data;
        Some((d.as_ptr() as usize - c0, d.len()))
    };
    let (at, n) = part(mesh, b"GEOC")?;
    let compute = &mesh[at..at + n];
    let (v, vn) = part(compute, b"GEOV")?;
    let (i, inn) = part(compute, b"GEOI")?;
    Some((compute, &compute[v..v + vn], &compute[i..i + inn]))
}

/// A bound mesh container without its compute form, and that form for the
/// bridge: words (compute bytes, vertex bytes, [`Info`] but its flags; bit 0:
/// the mesh stage's arguments end in a sampler table, bit 1: the indexed
/// form, bit 2: vertices in planes), the two containers after them.
/// The compute program takes the mesh stage's arguments, then the record and
/// the blocks (before the sampler table); the vertex program those two.
pub fn bind(mesh: &[u8], stage: &super::root::RootLayout) -> Option<(Vec<u8>, Vec<u8>)> {
    use super::root::{Param, ParamKind, Visibility};
    let (compute, vertex, info) = mesh_compute_parts(mesh)?;
    let without = |c: &[u8], drop: &[&[u8; 4]]| -> Option<Vec<u8>> {
        let c = Container::parse(c).ok()?;
        let parts: Vec<(&[u8; 4], &[u8])> =
            c.parts.iter().filter(|p| !drop.contains(&&p.fourcc.0)).map(|p| (&p.fourcc.0, p.data)).collect();
        Some(super::container::build(&parts))
    };
    let view = |kind, register| Param { kind, register, space: super::MEMORY_SPACE, visibility: Visibility::All };
    let mut root = stage.clone();
    root.params.push(view(ParamKind::Srv, GEO_RECORD));
    root.params.push(view(ParamKind::Uav, GEO_BLOCKS));
    root.params.iter_mut().for_each(|p| p.visibility = Visibility::All);
    root.samplers.iter_mut().for_each(|s| s.visibility = Visibility::All);
    let sampler = u32::from(!root.samplers.is_empty());
    root.flags = super::root::RootLayout::flags_for(true);
    let drawn = super::root::RootLayout {
        params: vec![view(ParamKind::Srv, GEO_RECORD), view(ParamKind::Srv, GEO_BLOCKS)],
        samplers: Vec::new(),
        flags: super::root::RootLayout::flags_for(false),
    };
    let compute = super::root::with_root_signature(&without(compute, &[b"GEOV", b"GEOI"])?, &root.serialize()).ok()?;
    let vertex = super::root::with_root_signature(vertex, &drawn.serialize()).ok()?;
    let mut out = Vec::with_capacity(36 + compute.len() + vertex.len());
    out.extend((compute.len() as u32).to_le_bytes());
    out.extend((vertex.len() as u32).to_le_bytes());
    let (sizes, flags) = info.split_at_checked(24)?;
    let flags = if flags.is_empty() { 0 } else { u32::from_le_bytes(flags.try_into().ok()?) };
    out.extend(sizes);
    out.extend((sampler | flags << 1).to_le_bytes());
    out.extend(compute);
    out.extend(vertex);
    Some((without(mesh, &[b"GEOC"])?, out))
}

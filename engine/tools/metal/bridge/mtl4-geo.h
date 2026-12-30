// Mesh draws as compute (WmGeo, metal-bridge.sh; WINMAC_MESH_COMPUTE=1) on the Metal 4 path: the jobs of a submission
// and the scan that fills them. mtl4-cmd-submit.h encodes them ahead of a render pass and draws from them.
// Under submit_lock.

#ifndef GT_GEO
#define GT_GEO 0x6E0E0ull
#endif

static int geo_spans(u64 k); // metal-bridge.sh

enum { M4_GEO_RING = 32, M4_GEO_REGIONS = 4000 };

// Where a draw's record has the vertex program's arguments: an indexed draw's own take a dword more.
#define M4_GEO_VA(G) ((G)->indexed ? 64u : 48u)

struct m4_geo_draw { __unsafe_unretained WmGeo *g; u64 out, args, h0, h1; };
struct m4_geo {
    int on, slot;
    u64 gpu, mem_gpu, len, mem_len;
    uint8_t *cpu;
    u64 *slots, slots_cap;     // by mesh draw of the submission: its first job + 1, 0 = stays a mesh draw
    struct m4_geo_draw *draws; // by job
    u64 jobs_n, jobs_cap, used, seen, scan_end, regions;
};

static __strong id<MTLBuffer> m4_geo_ring[M4_GEO_RING];
static u64 m4_geo_serial[M4_GEO_RING], m4_geo_last[M4_GEO_RING], m4_geo_newest;
static uint32_t *m4_geo_keys[M4_GEO_RING], *m4_geo_keys2[M4_GEO_RING];
static u64 m4_geo_keys_cap[M4_GEO_RING], m4_geo_keys_n[M4_GEO_RING];
static u64 m4_geo_submits, m4_geo_draws, m4_geo_done, m4_geo_back, m4_geo_batches, m4_geo_high, m4_geo_dropped, m4_geo_why[6];

// WINMAC_MESH_COMPUTE_SPLIT=0: only a barrier between the job that writes the dispatch arguments and the dispatches
// that read them. By default they are in two encoders, as the clamped dispatch arguments are.
static int m4_geo_split(void)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("WINMAC_MESH_COMPUTE_SPLIT"); on = !(e && e[0] == '0'); }
    return on;
}

// Takes a job buffer for a submission with `draws` mesh draws of `recs` records in all, whose records and arguments
// take `bytes`. `done`: the last serial the GPU is through with.
static void m4_geo_begin(struct m4_geo *q, u64 draws, u64 recs, u64 bytes, u64 done)
{
    static int use = -1;
    if (use < 0) {
        const char *e = getenv("WINMAC_MESH_COMPUTE_USE");
        use = !(e && e[0] == '0');
        e = getenv("WINMAC_MESH_COMPUTE_BIG_KB");
        geo_big = e && atoi(e) > 0 ? (u64)atoi(e) << 10 : 32768ull << 10;
    }
    if (!draws || !recs || !atomic_load(&geo_any) || !use || !geo_prep_pipeline()) return;
    u64 want = recs * sizeof(struct geo_job) + bytes + 65536 + 256;
    int slot = -1;
    for (int i = 0; i < M4_GEO_RING && slot < 0; i++)
        if (m4_geo_ring[i] && m4_geo_serial[i] <= done && m4_geo_ring[i].length >= want) slot = i;
    for (int i = 0; i < M4_GEO_RING && slot < 0; i++) {
        if (m4_geo_ring[i] && m4_geo_serial[i] > done) continue;
        u64 size = (want + want / 2 + 1048575) & ~1048575ull;
        id<MTLBuffer> made = [device newBufferWithLength:(NSUInteger)size
                                                 options:MTLResourceStorageModeShared | MTLResourceHazardTrackingModeUntracked];
        if (!made) return;
        if (m4_geo_ring[i]) unresident(m4_geo_ring[i]);
        make_resident(made);
        m4_geo_ring[i] = made;
        m4_geo_last[i] = m4_geo_keys_n[i] = 0;
        slot = i;
    }
    if (slot < 0) return;
    __unsafe_unretained id<MTLBuffer> buf = m4_geo_ring[slot];
    // The buffer's last use is over: what its batches took, and how many groups its draws had.
    const uint8_t *cpu = (const uint8_t *)buf.contents;
    for (u64 r = 1; r <= m4_geo_last[slot]; r++) {
        const uint32_t *c = (const uint32_t *)(cpu + buf.length - 16 * r);
        if (c[0] > m4_geo_high) m4_geo_high = c[0];
        m4_geo_dropped += c[1];
    }
    const struct geo_job *jobs = (const struct geo_job *)cpu;
    for (u64 j = 0; j < m4_geo_keys_n[slot]; j++) {
        const uint32_t *out = (const uint32_t *)(cpu + (jobs[j].out - buf.gpuAddress));
        uint32_t key2 = m4_geo_keys2[slot][j];
        geo_learn(m4_geo_keys[slot][j], out[7], jobs[j].group_bytes);
        geo_table[key2 & 0xffff] = (struct geo_seen_entry){key2, out[7], 0};
    }
    m4_geo_last[slot] = m4_geo_keys_n[slot] = 0;
    if (m4_geo_keys_cap[slot] < recs) {
        u64 cap = recs + recs / 2;
        free(m4_geo_keys[slot]); free(m4_geo_keys2[slot]);
        m4_geo_keys[slot] = malloc((size_t)cap * sizeof(uint32_t));
        m4_geo_keys2[slot] = malloc((size_t)cap * sizeof(uint32_t));
        m4_geo_keys_cap[slot] = m4_geo_keys[slot] && m4_geo_keys2[slot] ? cap : 0;
    }
    id<MTLBuffer> mem = geo_arena(m4_geo_high, m4_geo_newest, done);
    if (!mem) return;
    q->slots = calloc((size_t)draws, sizeof(u64));
    q->draws = calloc((size_t)recs + 1, sizeof(struct m4_geo_draw));
    if (!q->slots || !q->draws) { free(q->slots); free(q->draws); q->slots = NULL; q->draws = NULL; return; }
    q->slots_cap = draws; q->jobs_cap = recs;
    q->slot = slot;
    q->cpu = (uint8_t *)buf.contents; q->gpu = buf.gpuAddress; q->len = buf.length;
    q->mem_gpu = mem.gpuAddress; q->mem_len = mem.length;
    q->used = (recs * sizeof(struct geo_job) + 255) & ~255ull;
    q->on = 1;
}

// The first job + 1 of the next mesh draw, 0 for one that stays a mesh draw. Called once for every mesh draw.
static u64 m4_geo_next(struct m4_geo *q)
{
    if (!q->on) return 0;
    u64 n = q->seen++;
    return n < q->slots_cap ? q->slots[n] : 0;
}

// A mesh draw of no groups, left out before it is encoded (`native_empty_draw`). The scan has counted it: with its place
// not taken, every mesh draw behind it in the submission is drawn with the shapes of the one before it, in this frame
// only. WINMAC_MESH_COMPUTE_EMPTY=1 takes the place.
static u64 m4_geo_empties, m4_geo_repeats;
static void m4_geo_empty_draw(struct m4_geo *q)
{
    static int on = -1;
    if (on < 0) { const char *e = getenv("WINMAC_MESH_COMPUTE_EMPTY"); on = e && e[0] == '1'; }
    if (!q->on) return;
    m4_geo_empties++;
    if (on) (void)m4_geo_next(q);
}

// Commands that neither end a run nor matter to it.
static int m4_geo_passes_by(u64 k)
{
    return k == K_RASTER || k == K_VIEWPORTS || k == K_SCISSORS || k == K_BLEND_COLOR || k == K_STENCIL_REF || k == K_DRAW
        || k == K_DRAW_INDEXED || k == K_VERTEX_BUFFERS || k == K_DRAW_GEOMETRY || k == K_EXPAND_RECTS_INDIRECT;
}

// Where the run that begins inside a pass at `from` has to end at the latest. A later pass with a draw whose arguments
// are not clamped yet, or with rectangles to expand (its draws are clamped at its own start), begins a run of its own:
// were it scanned now, its draws would stay mesh draws here and be compute in other passes.
static u64 m4_geo_limit(const u64 *w, u64 words, u64 from, u64 k, const u64 *clamped)
{
    u64 pass = 0;
    for (u64 i = from; i < words;) {
        u64 h = w[i], kind = h & 0xffff, l = (h >> 16) & 0xffff;
        const u64 *c = w + i + 1;
        if (!l || l > words - i) return i;
        if (kind == K_PASS || kind == K_END_PASS) {
            if (!geo_spans(kind)) return i;
            if (kind == K_PASS) pass = i;
        } else if (kind == K_INDIRECT && l == 17) {
            if (c[0] == 2) return i;
            if (pass && c[4] && c[1] && !(clamped && clamped[k])) return pass;
            k++;
        } else if (kind == K_EXPAND_RECTS_INDIRECT) {
            if (pass) return pass;
        } else if (!m4_geo_passes_by(kind) && kind != K_RENDER_PIPELINE && kind != K_ARGS && kind != K_DRAW_MESH) {
            return i;
        }
        i += l;
    }
    return words;
}

// Makes the jobs of the mesh draws from `from` (inside a pass) to the end of the run, for one batch; how many.
// `k`: the next indirect command's place among the submission's. As the scan in `submit`.
static u64 m4_geo_scan(struct m4_geo *q, const u64 *w, u64 words, u64 from, u64 k, const u64 *clamped, u64 scratch_gpu)
{
    const u64 first = q->jobs_n, limit = m4_geo_limit(w, words, from, k, clamped);
    u64 i = from, n = q->seen, taken = 0, counter = 0, pipe = 0;
    __unsafe_unretained WmGeo *g = nil;
    const void *ap = NULL;
    u64 al = 0, ah0 = 0, ah1 = 0;
    // The last draw taken of a wire overlay's pipeline (g->once): its repeats, one for each place within the pixel, take
    // its shapes.
    struct { __unsafe_unretained WmGeo *g; const void *ap; const u64 *c; u64 al, ah0, ah1, kind, slot; } once = {0};
    while (i < limit) {
        u64 h = w[i], kind = h & 0xffff, l = (h >> 16) & 0xffff;
        const u64 *c = w + i + 1;
        if (kind == K_RENDER_PIPELINE) {
            pipe = c[0]; g = geo_of(pipe);
        } else if (kind == K_ARGS && l == 6) {
            if (c[0] == 2) { ap = (const void *)(uintptr_t)c[1]; al = c[2]; if (c[3]) ah0 = c[3]; if (c[4]) ah1 = c[4]; }
        } else if (kind == K_PASS) {
            if (taken > q->mem_len / 2) break; // enough for one batch
            g = nil; pipe = 0;
        } else if (kind == K_DRAW_MESH || (kind == K_INDIRECT && l == 17)) {
            const int ind = kind == K_INDIRECT;
            u64 recs = 1, in = 0;
            uint32_t groups = 0;
            int take = g != nil && ap != NULL;
            if (ind) {
                u64 at = clamped ? clamped[k] : 0;
                k++;
                if (c[0] != 3) { i += l; continue; }
                recs = c[4];
                if (!at || at == ~0ull || !recs || !scratch_gpu) take = 0;
                else in = scratch_gpu + at;
            } else {
                groups = (uint32_t)c[0];
                if (c[1] != 1 || c[2] != 1 || !c[0] || c[0] > 65535) take = 0;
            }
            u64 slot = n++;
            uint32_t key = geo_key_of(pipe, ind ? c[1] : 0, ind ? c[2] : groups, ind ? c[3] : 0);
            // The same draw of an earlier frame: by its arguments' address, else the pipeline's n-th draw.
            struct geo_nth *nt = &geo_nths[(pipe >> 4 ^ pipe >> 14) & 1023];
            if (nt->pipe != pipe || nt->submit != m4_geo_submits) *nt = (struct geo_nth){pipe, m4_geo_submits, 0};
            uint32_t key2 = geo_key_of(pipe, 0x6e7468, nt->n++, recs);
            m4_geo_why[5]++;
            if (!take) {
                m4_geo_why[!g ? 0 : !ap ? 1 : ind ? 2 : !c[0] ? 3 : 4]++;
                i += l;
                continue;
            }
            if (g->once && once.slot && once.g == g && once.kind == kind && once.al == al && once.ah0 == ah0 && once.ah1 == ah1
                && slot < q->slots_cap && !memcmp(once.c, c, (ind ? 7 : 3) * sizeof(u64)) && !memcmp(once.ap, ap, (size_t)al)) {
                q->slots[slot] = once.slot;
                m4_geo_repeats++;
                i += l;
                continue;
            }
            const struct geo_seen_entry *e1 = &geo_table[key & 0xffff], *e2 = &geo_table[key2 & 0xffff];
            u64 gs = 0;
            int known = 1, measure = 0;
            if (!ind) gs = groups;
            else if (e1->key == key) gs = e1->groups;
            else if (e2->key == key2) gs = e2->groups;
            else known = 0;
            u64 need = gs * recs * g->group_bytes;
            // One not seen before is taken as well: it must go the same way in the depth pass and the colour pass.
            if (!known) geo_measured++;
            else if (need > geo_big) { measure = 1; geo_big_left++; }
            else if (taken + need > q->mem_len / 8 * 7) { measure = 1; geo_full_left++; }
            else taken += (need + 255) & ~255ull;
            if (measure && !ind) { i += l; continue; }
            if (q->regions < M4_GEO_REGIONS && slot < q->slots_cap && q->jobs_n + recs <= q->jobs_cap
                && q->used + 32 + recs * (144 + al + 24 + 15) <= q->len - 65536) {
                if (!counter) { counter = q->len - 16 * ++q->regions; memset(q->cpu + counter, 0, 16); }
                if (!measure) q->slots[slot] = q->jobs_n + 1;
                if (!measure && g->once) { once.g = g; once.ap = ap; once.c = c; once.al = al; once.ah0 = ah0; once.ah1 = ah1; once.kind = kind; once.slot = q->jobs_n + 1; }
                for (u64 r = 0; r < recs; r++) {
                    u64 out = q->used, va = M4_GEO_VA(g), args = out + va + 16, room = al, tail = 0;
                    // {record, dispatch, draw}: zero until the GPU has written them, so that after a GPU error nothing
                    // is drawn by what an earlier submission left here. Then both programs' arguments.
                    memset(q->cpu + out, 0, va);
                    *(u64 *)(q->cpu + out + va) = q->gpu + out;
                    *(u64 *)(q->cpu + out + va + 8) = q->mem_gpu;
                    memcpy(q->cpu + args, ap, (size_t)al);
                    if (g->sampler && al >= 8) { room = al - 8; memcpy(&tail, (const uint8_t *)ap + room, 8); }
                    while (room & 7) q->cpu[args + room++] = 0;
                    *(u64 *)(q->cpu + args + room) = q->gpu + out;
                    *(u64 *)(q->cpu + args + room + 8) = q->mem_gpu;
                    if (g->sampler) *(u64 *)(q->cpu + args + room + 16) = tail;
                    q->used = (args + room + 24 + 15) & ~15ull;
                    ((struct geo_job *)q->cpu)[q->jobs_n] = (struct geo_job){
                        .in = in ? in + 20 * r : 0, .out = q->gpu + out, .counter = q->gpu + counter,
                        .groups = groups, .group_bytes = g->group_bytes, .max_prims = measure ? 0 : (g->max_prims | g->indexed << 31),
                        .cap = (uint32_t)(q->mem_len >> 8),
                    };
                    q->draws[q->jobs_n] = (struct m4_geo_draw){ .g = measure ? nil : g, .out = out, .args = args, .h0 = ah0, .h1 = ah1 };
                    if (q->jobs_n < m4_geo_keys_cap[q->slot]) {
                        m4_geo_keys[q->slot][q->jobs_n] = key;
                        m4_geo_keys2[q->slot][q->jobs_n] = key2;
                        m4_geo_keys_n[q->slot] = q->jobs_n + 1;
                    }
                    q->jobs_n++;
                }
            }
        }
        i += l;
    }
    q->scan_end = i;
    return q->jobs_n - first;
}

// After the last command. `serial`: the submission's, 0 when none of it was committed.
static void m4_geo_end(struct m4_geo *q, u64 serial)
{
    if (!q->on) return;
    free(q->slots); free(q->draws);
    q->on = 0;
    if (!serial) { m4_geo_keys_n[q->slot] = 0; return; }
    m4_geo_serial[q->slot] = m4_geo_newest = serial;
    m4_geo_last[q->slot] = q->regions;
    m4_geo_submits++; m4_geo_draws += q->seen; m4_geo_batches += q->regions;
    static int stats = -1;
    if (stats < 0) { const char *e = getenv("WINMAC_MESH_COMPUTE_STATS"); stats = e && atoi(e); }
    if (stats && m4_geo_submits % 64 == 0) {
        fprintf(stderr, "winmac_metal: mesh compute (Metal 4): pipelines %llu refused %llu; submits %llu mesh draws %llu as compute %llu left %llu batches %llu (scanned %llu: no form %llu, no args %llu, unclamped %llu, zero %llu, 3d %llu) most %llu KB dropped %llu; big left %llu unknown %llu full %llu; empty %llu repeats %llu\n",
                atomic_load(&geo_made), atomic_load(&geo_failed), m4_geo_submits, m4_geo_draws, m4_geo_done, m4_geo_back, m4_geo_batches,
                m4_geo_why[5], m4_geo_why[0], m4_geo_why[1], m4_geo_why[2], m4_geo_why[3], m4_geo_why[4], m4_geo_high / 4, m4_geo_dropped,
                geo_big_left, geo_measured, geo_full_left, m4_geo_empties, m4_geo_repeats);
    }
}

// WINMAC_FG_TEXT=1 (off unless set; Silvex sets it): text, the map and other things that stand still on screen stay whole in
// the frames 3x and 4x make. The projection moves each picture with the world below, so without a HUD taken apart from it
// (`split`) letters are torn. Once for each real frame a mask of what stood still while the world under it moved is made, then each made frame is repaired:
// the letters come from the real frame, and a pixel that took its colour from a letter takes it from the other frame.
//
// Measured with silvex-core's tests/compare.sh on a made-up scene with known pictures between its frames.
// Part of Silvex, not of WinMac. Included by tools/macos/metal-bridge.sh. Guarded by `submit_lock`.
static NSString *const STILL_TEXT = @
    "#include <metal_stdlib>\n"
    "using namespace metal;\n"
    "struct Part { float2 scale; float t; };\n"
    "constexpr sampler ps(filter::nearest, address::clamp_to_edge);\n"
    "constexpr sampler ls(filter::linear, address::clamp_to_edge);\n"
    "kernel void still_mask(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]], texture2d<float> motion [[texture(2)]],\n"
    "    texture2d<float, access::write> out [[texture(3)]], texture2d<float> was [[texture(4)]], constant Part &m [[buffer(0)]], uint2 at [[thread_position_in_grid]]) {\n"
    "    int2 size(b.get_width(), b.get_height());\n"
    "    float2 moved = motion.sample(ps, (float2(at) + 0.5f) / float2(size)).rg * m.scale * float2(size);\n"
    // Two frames are not enough to tell: a dark door that passes is the same black in both by chance, and pieces of it stayed
    // behind as black blocks. So a pixel has to stand still in three real frames, and `was` counts them. While nothing moves
    // there is nothing to tell, and what is known stays.
    "    half3 here = abs(half3(b.read(at).rgb) - half3(a.read(at).rgb));\n"
    "    bool same = max3(here.r, here.g, here.b) < 0.03h;\n"
    "    float still = same ? was.read(at).r : 0;\n"
    "    if (same && dot(moved, moved) > 2) {\n"
    // Standing still explains the 3 x 3 around it, and moving with the world does not. Dark walls and slow turns look nearly
    // the same in both frames, and were taken for text while only the first was asked: patches of them stood still.
    "        float2 to = (float2(at) + 0.5f) / float2(size) + motion.sample(ps, (float2(at) + 0.5f) / float2(size)).rg * m.scale;\n"
    "        half stays = 0, moves = 0;\n"
    "        for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {\n"
    "            uint2 p = uint2(clamp(int2(at) + int2(x, y), 0, size - 1));\n"
    "            half3 c = half3(b.read(p).rgb), d = abs(c - half3(a.read(p).rgb));\n"
    "            half3 e = abs(c - half3(a.sample(ls, to + float2(x, y) / float2(size)).rgb));\n"
    "            half own = x == 0 && y == 0 ? 3 : 1;\n"
    "            stays += own * max3(d.r, d.g, d.b); moves += own * max3(e.r, e.g, e.b);\n"
    "        }\n"
    "        if (moves > 0.6h && moves > 3 * stays) still = min(still + 0.34f, 1.0f);\n"
    "        else if (stays > moves) still = 0;\n"
    "    }\n"
    "    out.write(still, at);\n"
    "}\n"
    // The inside of a letter can look the same under both. It counts when it stands still and such a pixel is close by.
    "inline bool text_at(float2 uv, texture2d<float> a, texture2d<float> b, texture2d<float> mask) {\n"
    "    float2 px = 1 / float2(mask.get_width(), mask.get_height());\n"
    "    float near = mask.sample(ps, uv).r;\n"
    "    for (int i = 0; i < 4; i++) near = max(near, mask.sample(ps, uv + px * float2(i & 1 ? 2 : -2, i & 2 ? 2 : -2)).r);\n"
    "    for (int i = 0; i < 4; i++) near = max(near, mask.sample(ps, uv + px * float2(i < 2 ? (i ? 6 : -6) : 0, i < 2 ? 0 : (i == 2 ? 6 : -6))).r);\n"
    "    if (near < 0.9f) return false;\n"
    "    float3 d = abs(b.sample(ps, uv).rgb - a.sample(ps, uv).rgb);\n"
    "    return max3(d.r, d.g, d.b) < 0.03f;\n"
    "}\n"
    "kernel void still_keep(texture2d<float> a [[texture(0)]], texture2d<float> b [[texture(1)]], texture2d<float> motion [[texture(2)]],\n"
    "    texture2d<float> mask [[texture(3)]], texture2d<float, access::write> out [[texture(4)]], constant Part &m [[buffer(0)]],\n"
    "    uint2 at [[thread_position_in_grid]]) {\n"
    "    float2 p = (float2(at) + 0.5f) / float2(out.get_width(), out.get_height());\n"
    "    if (text_at(p, a, b, mask)) { out.write(b.read(at), at); return; }\n"
    "    float2 d = motion.sample(ps, p).rg * m.scale, q = p - (1 - m.t) * d;\n"
    "    d = motion.sample(ps, q).rg * m.scale; q = p - (1 - m.t) * d;\n"
    "    bool tb = text_at(q, a, b, mask), ta = text_at(q + d, a, b, mask);\n"
    "    if (!ta && !tb) return;\n"
    "    if (ta && tb) out.write(mix(a.read(at), b.read(at), m.t), at);\n"
    "    else out.write(ta ? b.sample(ls, q) : a.sample(ls, q + d), at);\n"
    "}\n";

struct still_part { vector_float2 scale; float t, pad; };
static id<MTLComputePipelineState> still_mask_pso, still_keep_pso;
static id<MTLTexture> still_mask_tex, still_was_tex;    // the mask, and the one of the real frame before

static BOOL still_text_on(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *e = getenv("WINMAC_FG_TEXT");
        if (!e || strcmp(e, "1")) return;
        NSError *err = nil;
        id<MTLLibrary> lib = [device newLibraryWithSource:STILL_TEXT options:nil error:&err];
        id<MTLComputePipelineState> one = lib ? [device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"still_mask"] error:&err] : nil;
        id<MTLComputePipelineState> two = one ? [device newComputePipelineStateWithFunction:[lib newFunctionWithName:@"still_keep"] error:&err] : nil;
        if (!two) { fprintf(stderr, "winmac_metal: WINMAC_FG_TEXT is off: %s\n", err.localizedDescription.UTF8String ?: "?"); return; }
        still_mask_pso = one; still_keep_pso = two;
        fprintf(stderr, "winmac_metal: text stays whole in made frames (WINMAC_FG_TEXT)\n");
    });
    return still_keep_pso != nil;
}

// Before `m`'s frames are encoded. NO: nothing to repair with.
static BOOL still_text_ready(const struct fg_multi *m)
{
    if (!still_text_on()) return NO;
    NSUInteger w = m->cur.width, h = m->cur.height;
    if (!still_mask_tex || still_mask_tex.width != w || still_mask_tex.height != h) {
        if (still_mask_tex) defer_unresident(still_mask_tex);
        if (still_was_tex) defer_unresident(still_was_tex);
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:w height:h mipmapped:NO];
        d.storageMode = MTLStorageModePrivate;
        d.hazardTrackingMode = MTLHazardTrackingModeUntracked;
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
        still_mask_tex = [device newTextureWithDescriptor:d];
        still_was_tex = still_mask_tex ? [device newTextureWithDescriptor:d] : nil;
        if (!still_was_tex) { still_mask_tex = nil; return NO; }
        make_resident(still_mask_tex); make_resident(still_was_tex);
        os_unfair_lock_lock(&residency_lock);
        drain_pending_residency();
        if (residency_dirty) { pace_residency(residency); if (keep_ms() || detach_on()) keep_resident(); residency_dirty = 0; }
        os_unfair_lock_unlock(&residency_lock);
    }
    id<MTLTexture> last = still_mask_tex;
    still_mask_tex = still_was_tex; still_was_tex = last;
    if (m->retain) { [m->retain addObject:still_mask_tex]; [m->retain addObject:still_was_tex]; }
    return YES;
}
static struct still_part still_part_of(const struct fg_multi *m, id<MTLTexture> mv, int made)
{
    return (struct still_part){ { m->mv_sx / mv.width, m->mv_sy / mv.height }, (float)m->at[made], 0 };
}
// After them, in the same command buffer.
static void still_text_m3(id<MTLCommandBuffer> cb, const struct fg_multi *m, id<MTLTexture> mv, int from, int count, BOOL mask)
{
    id<MTLComputeCommandEncoder> e = [cb computeCommandEncoder];
    [e waitForFence:fence];
    [e setTexture:m->prev atIndex:0]; [e setTexture:m->cur atIndex:1]; [e setTexture:mv atIndex:2]; [e setTexture:still_mask_tex atIndex:3];
    MTLSize all = MTLSizeMake(m->cur.width, m->cur.height, 1), group = MTLSizeMake(16, 8, 1);
    struct still_part p = still_part_of(m, mv, from);
    [e setBytes:&p length:sizeof p atIndex:0];
    if (mask) {
        [e setTexture:still_was_tex atIndex:4];
        [e setComputePipelineState:still_mask_pso];
        [e dispatchThreads:all threadsPerThreadgroup:group];
        [e memoryBarrierWithScope:MTLBarrierScopeTextures];
    }
    [e setComputePipelineState:still_keep_pso];
    for (int i = from; i < from + count; i++) {
        p = still_part_of(m, mv, i);
        [e setBytes:&p length:sizeof p atIndex:0];
        [e setTexture:m->out[i] atIndex:4];
        [e dispatchThreads:all threadsPerThreadgroup:group];
    }
    [e updateFence:fence];
    [e endEncoding];
}

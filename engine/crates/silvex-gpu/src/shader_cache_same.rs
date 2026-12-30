//! Versions of `shader_cache.rs` that write the same entries. That file's text is part of every saved shader's key,
//! so a change of names in it alone would throw all of them away. The pairs are BLAKE3 of the text, new and earlier.

const SAME: &[(&str, &str)] = &[
    (
        "9cbc11a2f1e204895022ad54d0308001ef7e42a4328c6b51803a2255eb9dd244",
        "65d9b8cc5c9dafddeb5949469e2d5b828e1bad867c483ce3026871d702ae4492",
    ),
    // Ours: the same file with the forms for M1 and M2, on engine 1.3-33 and on 1.3-29.
    (
        "83f4c4fe8a20fb77d05b851f2c09371004070319cb5e661ff951d08e6982ce8c",
        "b2a13ed3c3dfb69e46757180773342f10e2145cbfdf7d96487ece4a27498b136",
    ),
];

/// The hash saved shaders are kept under: always that of the text they were first made with. The program carries another
/// name now, which changed the text and nothing else. Whoever changes how shaders are saved has to change this one.
pub(crate) fn earlier(hash: [u8; 32]) -> [u8; 32] {
    SAME.last().and_then(|(_, old)| blake3::Hash::from_hex(old).ok()).map_or(hash, |h| *h.as_bytes())
}

// kostya-base64 — Track 2 port of vs/bench/kostya/base64.js.
// Variant: rules-faithful (see ../README.md). Codec: hand-rolled
// (Rust std has no base64), same construction as the C reference.

const ALPHABET: &[u8; 64] =
    b"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

fn decode_val(c: u8) -> u32 {
    match c {
        b'A'..=b'Z' => (c - b'A') as u32,
        b'a'..=b'z' => (c - b'a') as u32 + 26,
        b'0'..=b'9' => (c - b'0') as u32 + 52,
        b'+' => 62,
        b'/' => 63,
        _ => 0, // '=' padding
    }
}

fn encode(input: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity((input.len() + 2) / 3 * 4);
    for chunk in input.chunks(3) {
        let b0 = chunk[0] as u32;
        let b1 = *chunk.get(1).unwrap_or(&0) as u32;
        let b2 = *chunk.get(2).unwrap_or(&0) as u32;
        out.push(ALPHABET[(b0 >> 2) as usize]);
        out.push(ALPHABET[(((b0 & 3) << 4) | (b1 >> 4)) as usize]);
        out.push(if chunk.len() > 1 {
            ALPHABET[(((b1 & 15) << 2) | (b2 >> 6)) as usize]
        } else {
            b'='
        });
        out.push(if chunk.len() > 2 {
            ALPHABET[(b2 & 63) as usize]
        } else {
            b'='
        });
    }
    out
}

fn decode(input: &[u8]) -> Vec<u8> {
    let mut out = Vec::with_capacity(input.len() / 4 * 3);
    for chunk in input.chunks(4) {
        let v0 = decode_val(chunk[0]);
        let v1 = decode_val(chunk[1]);
        let v2 = if chunk[2] == b'=' { 0 } else { decode_val(chunk[2]) };
        let v3 = if chunk[3] == b'=' { 0 } else { decode_val(chunk[3]) };
        out.push(((v0 << 2) | (v1 >> 4)) as u8);
        if chunk[2] != b'=' {
            out.push(((v1 << 4) | (v2 >> 2)) as u8);
        }
        if chunk[3] != b'=' {
            out.push(((v2 << 6) | v3) as u8);
        }
    }
    out
}

fn fnv1a(p: &[u8]) -> u64 {
    let mut h: u64 = 14695981039346656037;
    for &b in p {
        h ^= b as u64;
        h = h.wrapping_mul(1099511628211);
    }
    h
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let size: usize = args.get(1).and_then(|a| a.parse().ok()).unwrap_or(131072);
    let reps: usize = args.get(2).and_then(|a| a.parse().ok()).unwrap_or(8192);

    let mut buf = vec![0u8; size];
    let mut s: u32 = 0x9E3779B9;
    for b in buf.iter_mut() {
        s ^= s << 13;
        s ^= s >> 17;
        s ^= s << 5;
        *b = (s & 0xFF) as u8;
    }

    let mut s_encoded: u64 = 0;
    let mut s_decoded: u64 = 0;
    let mut enc: Vec<u8> = Vec::new();
    let mut dec: Vec<u8> = Vec::new();
    for _ in 0..reps {
        enc = encode(&buf);
        s_encoded += enc.len() as u64;
        dec = decode(&enc);
        s_decoded += dec.len() as u64;
    }

    println!("sums {} {}", s_encoded, s_decoded);
    println!("encoded {} {:016x}", enc.len(), fnv1a(&enc));
    println!("decoded {} {:016x}", dec.len(), fnv1a(&dec));
    println!("input {:016x}", fnv1a(&buf));
    println!("head {}", std::str::from_utf8(&enc[..64]).unwrap());
    println!("tail {}", std::str::from_utf8(&enc[enc.len() - 16..]).unwrap());
}

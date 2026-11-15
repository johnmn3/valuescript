//! rsfast.rs — the lane's FAST Rust control for the 1BRC shootout (perf-1brc-stream, 2026-10-25): the techniques of
//! the top Rust entries — mmap of the whole file (libc via extern "C", no crates), N std threads over byte ranges cut
//! at newlines, an 8-byte SWAR scan for ';' (the has-zero-byte trick + trailing_zeros), the branchless temperature
//! parse (the decimal point by trailing_zeros, the digits gathered by one multiply), a per-thread open-addressing
//! table keyed by a word hash with a full-name compare, and an exact integer-tenths merge. Output byte-identical to
//! jsref.mjs / bench_parallel_wasm.vs (sorted as the bench sorts its entry strings).
//!
//!   rustc -C opt-level=3 -C target-cpu=native -o rsfast rsfast.rs;  ./rsfast <file> [--workers N]
//! stderr at exit: `rsfast: wall_ms=W workers=N rows=R`.
use std::collections::HashMap;
use std::ffi::CString;
use std::io::Write;
use std::time::Instant;

extern "C" {
    fn open(path: *const i8, flags: i32, ...) -> i32;
    fn mmap(addr: *mut u8, len: usize, prot: i32, flags: i32, fd: i32, off: i64) -> *mut u8;
    fn madvise(addr: *mut u8, len: usize, advice: i32) -> i32;
}
const O_RDONLY: i32 = 0;
const PROT_READ: i32 = 1;
const MAP_PRIVATE: i32 = 2;
const MAP_FIXED: i32 = 0x10;
const MAP_ANONYMOUS: i32 = 0x20;
const MADV_SEQUENTIAL: i32 = 2;
const MADV_WILLNEED: i32 = 3;

const TBITS: u32 = 14;
const TSIZE: usize = 1 << TBITS;
const TMASK: usize = TSIZE - 1;

#[derive(Clone, Copy)]
struct Slot { h: u64, name: usize, len: u32, min: i32, max: i32, cnt: i32, sum: i64 }

#[inline(always)]
fn load64(b: &[u8], p: usize) -> u64 {
    let mut w = [0u8; 8];
    w.copy_from_slice(&b[p..p + 8]);
    u64::from_le_bytes(w)
}

fn scan(b: &[u8], start: usize, end: usize) -> (Vec<Slot>, u64) {
    let mut tab = vec![Slot { h: 0, name: 0, len: 0, min: 0, max: 0, cnt: 0, sum: 0 }; TSIZE];
    let mut p = start;
    let mut rows = 0u64;
    while p < end {
        let ls = p;
        let mut h = 0u64;
        let mut q = ls;
        let (w, t) = loop {
            let w = load64(b, q);
            let x = w ^ 0x3B3B3B3B3B3B3B3B;
            let t = x.wrapping_sub(0x0101010101010101) & !x & 0x8080808080808080;
            if t != 0 { break (w, t); }
            h = (h ^ w).wrapping_mul(0x9E3779B97F4A7C15);
            q += 8;
        };
        let pos = (t.trailing_zeros() >> 3) as usize;
        let mask = if pos == 0 { 0 } else { (1u64 << (pos * 8)) - 1 };
        h = (h ^ (w & mask)).wrapping_mul(0x9E3779B97F4A7C15);
        let len = (q + pos - ls) as u32;
        let tp = q + pos + 1;
        let tw = load64(b, tp);
        let dsp = (!tw & 0x10101000).trailing_zeros();
        let signed = ((!tw << 59) as i64) >> 63;
        let dmask = !(signed as u64 & 0xFF);
        let digits = ((tw & dmask) << (28 - dsp)) & 0x0F000F0F00;
        let absv = (digits.wrapping_mul(0x640a0001) >> 32) & 0x3FF;
        let temp = ((absv as i64 ^ signed) - signed) as i32;
        p = tp + (dsp as usize >> 3) + 3;
        let hk = h ^ (h >> 29);
        let mut i = hk as usize & TMASK;
        loop {
            let s = &mut tab[i];
            if s.cnt == 0 {
                *s = Slot { h: hk, name: ls, len, min: temp, max: temp, cnt: 1, sum: temp as i64 };
                break;
            }
            if s.h == hk && s.len == len && b[s.name..s.name + len as usize] == b[ls..ls + len as usize] {
                if temp < s.min { s.min = temp; }
                if temp > s.max { s.max = temp; }
                s.sum += temp as i64;
                s.cnt += 1;
                break;
            }
            i = (i + 1) & TMASK;
        }
        rows += 1;
    }
    (tab, rows)
}

fn fmt_tenths(v: i64) -> String {
    let neg = v < 0; let a = if neg { -v } else { v };
    format!("{}{}.{}", if neg { "-" } else { "" }, a / 10, a % 10)
}
fn round_div(a: i64, b: i64) -> i64 { let neg = a < 0; let aa = if neg { -a } else { a }; let q = (aa + b / 2) / b; if neg { -q } else { q } }

fn main() {
    let mut file = None; let mut n = 1usize;
    let argv: Vec<String> = std::env::args().collect();
    let mut i = 1;
    while i < argv.len() {
        if argv[i] == "--workers" { i += 1; n = argv[i].parse().unwrap(); } else { file = Some(argv[i].clone()); }
        i += 1;
    }
    let file = file.expect("usage: rsfast <file> [--workers N]");
    let t0 = Instant::now();
    let len = std::fs::metadata(&file).unwrap().len() as usize;
    let cpath = CString::new(file.clone()).unwrap();
    let b: &'static [u8] = unsafe {
        let fd = open(cpath.as_ptr(), O_RDONLY);
        assert!(fd >= 0, "open");
        let p = mmap(std::ptr::null_mut(), len + 4096, PROT_READ, MAP_PRIVATE, fd, 0);
        assert!(p as isize != -1, "mmap");
        if len & 4095 == 0 { mmap(p.add(len), 4096, PROT_READ, MAP_PRIVATE | MAP_FIXED | MAP_ANONYMOUS, -1, 0); }
        madvise(p, len, MADV_SEQUENTIAL); madvise(p, len, MADV_WILLNEED);
        std::slice::from_raw_parts(p, len + 8)
    };
    let cs = len / n;
    let mut bounds = Vec::new();
    let mut s = 0usize;
    for k in 0..n {
        let mut e = if k == n - 1 { len } else { s + cs };
        if e < len { while e < len && b[e - 1] != b'\n' { e += 1; } }
        bounds.push((s, e)); s = e;
    }
    let parts: Vec<(Vec<Slot>, u64)> = std::thread::scope(|sc| {
        let hs: Vec<_> = bounds.iter().map(|&(s, e)| sc.spawn(move || scan(b, s, e))).collect();
        hs.into_iter().map(|h| h.join().unwrap()).collect()
    });
    let mut m: HashMap<&[u8], (i32, i64, i32, i64)> = HashMap::new();
    let mut rows = 0u64;
    for (tab, r) in &parts {
        rows += r;
        for s in tab.iter().filter(|s| s.cnt > 0) {
            let name = &b[s.name..s.name + s.len as usize];
            let e = m.entry(name).or_insert((s.min, 0, s.max, 0));
            if s.min < e.0 { e.0 = s.min; } if s.max > e.2 { e.2 = s.max; } e.1 += s.sum; e.3 += s.cnt as i64;
        }
    }
    let mut entries: Vec<String> = m.iter().map(|(k, v)| format!("{}={}/{}/{}", String::from_utf8_lossy(k), fmt_tenths(v.0 as i64), fmt_tenths(round_div(v.1, v.3)), fmt_tenths(v.2 as i64))).collect();
    entries.sort();
    let out = format!("{{{}}}\nstations={}\n", entries.join(", "), entries.len());
    std::io::stdout().write_all(out.as_bytes()).unwrap();
    eprintln!("rsfast: wall_ms={} workers={} rows={}", t0.elapsed().as_millis(), n, rows);
}

//! Conformance for the Rust counting-allocator adapter.
//!
//! Pattern A: one `Vec<[u64; 2]>` filled to exactly 1,000,000 elements
//! after `with_capacity(1_000_000)` — one backing allocation of exactly
//! 16,000,000 B, retained at the closing snapshot.
//!   predicted live delta = 16,000,000 B; alloc delta ~= that.
//! Pattern B: 100,000 individual `Box<[u64; 2]>` retained in a
//! pre-sized Vec — boxes 100,000 x 16 B = 1,600,000 B plus the Vec's
//! pointer array 100,000 x 8 B = 800,000 B.
//!   predicted live delta = 2,400,000 B; alloc count delta = 100,001.
//!
//! Tolerances: bytes ±1%, count ±10 — the runtime may interleave small
//! bookkeeping allocations in the window (the Go adapter's finding was
//! the same shape: counts are exact only up to runtime noise).
//!
//! `--dhat-a` runs pattern A only, for the DHAT validation subset.

use membench_rust_adapter::{reset, snapshot};

fn pct_err(got: f64, want: f64) -> f64 {
    (got - want).abs() / want * 100.0
}

fn pattern_a() -> Vec<[u64; 2]> {
    let mut v: Vec<[u64; 2]> = Vec::with_capacity(1_000_000);
    for i in 0..1_000_000u64 {
        v.push([i, i.wrapping_mul(3)]);
    }
    v
}

fn main() {
    let dhat_a_only = std::env::args().any(|a| a == "--dhat-a");

    // ---- pattern A ----
    reset();
    let (b0, c0, l0) = snapshot();
    let va = pattern_a();
    let (b1, c1, l1) = snapshot();
    let a_live = (l1 - l0) as f64;
    let a_alloc = (b1 - b0) as f64;
    let a_count = c1 - c0;
    let a_err = pct_err(a_live, 16_000_000.0);
    std::hint::black_box(&va);

    if dhat_a_only {
        println!(
            "dhat-a: alloc_delta={} live_delta={} sink={}",
            b1 - b0,
            l1 - l0,
            va[123_456][1]
        );
        return;
    }

    // ---- pattern B ----
    reset();
    let (b0, c0, l0) = snapshot();
    let mut boxes: Vec<Box<[u64; 2]>> = Vec::with_capacity(100_000);
    for i in 0..100_000u64 {
        boxes.push(Box::new([i, i + 1]));
    }
    let (b1, c1, l1) = snapshot();
    let b_live = (l1 - l0) as f64;
    let b_alloc = (b1 - b0) as f64;
    let b_count = (c1 - c0) as f64;
    let b_err = pct_err(b_live, 2_400_000.0);
    let count_err = (b_count - 100_001.0).abs();
    std::hint::black_box(&boxes);

    let pass = a_err <= 1.0 && b_err <= 1.0 && count_err <= 10.0;
    let verdict = if pass { "pass" } else { "fail" };
    println!(
        r##"{{"adapter":"rust-counting-globalalloc","language":"rust","adapter_quality":"exact","alloc_bytes":{},"alloc_count":{},"live_bytes":{},"conformance":{{"pattern":"A: Vec<[u64;2]> x 1,000,000 (with_capacity); B: 100,000 Box<[u64;2]> in a pre-sized Vec","predicted_bytes":16000000,"reported_bytes":{},"error_pct":{:.4},"tolerance_pct":1.0,"pattern_b":{{"predicted_live":2400000,"live":{},"alloc_bytes":{},"error_pct":{:.4},"count_delta":{},"count_error":{}}},"verdict":"{}"}}"##,
        a_alloc as u64,
        a_count,
        a_live as u64,
        a_live as u64,
        a_err,
        b_live as u64,
        b_alloc as u64,
        b_err,
        b_count as u64,
        count_err as u64,
        verdict
    );
    std::process::exit(if pass { 0 } else { 1 });
}

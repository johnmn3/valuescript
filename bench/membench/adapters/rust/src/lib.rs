//! Rust adapter: a counting `GlobalAlloc` wrapping `std::alloc::System`.
//!
//! This is the pattern the brief names (divan's `AllocProfiler`,
//! `alloc_tracker`): intercept every allocation at the global-allocator
//! seam and count REQUESTED layout sizes — the same semantics as the C
//! adapter's interposer:
//!   alloc_bytes  = sum of requested sizes (realloc counts growth only)
//!   alloc_count  = number of allocation calls
//!   live_bytes   = requested bytes not yet deallocated
//!
//! Hand-rolled instead of depending on divan/alloc_tracker so the
//! adapter builds with zero crates (no network assumption). The
//! counters are plain atomics; the measured regions in the conformance
//! program are single-threaded, and atomic adds keep the numbers sound
//! if a runtime thread allocates concurrently (it would be counted,
//! which is the truthful behaviour for a process-level witness).

use std::alloc::{GlobalAlloc, Layout, System};
use std::sync::atomic::{AtomicI64, AtomicU64, Ordering};

pub static ALLOC_BYTES: AtomicU64 = AtomicU64::new(0);
pub static ALLOC_COUNT: AtomicU64 = AtomicU64::new(0);
pub static LIVE_BYTES: AtomicI64 = AtomicI64::new(0);

pub struct CountingAlloc;

#[global_allocator]
pub static GLOBAL: CountingAlloc = CountingAlloc;

unsafe impl GlobalAlloc for CountingAlloc {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let p = System.alloc(layout);
        if !p.is_null() {
            ALLOC_BYTES.fetch_add(layout.size() as u64, Ordering::Relaxed);
            ALLOC_COUNT.fetch_add(1, Ordering::Relaxed);
            LIVE_BYTES.fetch_add(layout.size() as i64, Ordering::Relaxed);
        }
        p
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        LIVE_BYTES.fetch_sub(layout.size() as i64, Ordering::Relaxed);
        System.dealloc(ptr, layout);
    }

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        // Same accounting as the C adapter: growth only in the total;
        // live moves by the signed delta; the call itself is not a
        // fresh allocation in the count.
        let p = System.realloc(ptr, layout, new_size);
        if !p.is_null() {
            if new_size > layout.size() {
                ALLOC_BYTES.fetch_add((new_size - layout.size()) as u64, Ordering::Relaxed);
            }
            LIVE_BYTES.fetch_add(new_size as i64 - layout.size() as i64, Ordering::Relaxed);
        }
        p
    }

    // alloc_zeroed: the trait default routes through alloc() above, so
    // it is counted exactly once with no override needed.
}

/// (alloc_bytes, alloc_count, live_bytes)
pub fn snapshot() -> (u64, u64, i64) {
    (
        ALLOC_BYTES.load(Ordering::Relaxed),
        ALLOC_COUNT.load(Ordering::Relaxed),
        LIVE_BYTES.load(Ordering::Relaxed),
    )
}

/// Zero the counters. Allocations made before this call (runtime
/// startup) become invisible to later snapshots' totals, and their
/// eventual frees will drive live_bytes negative from this baseline —
/// the conformance program therefore snapshots DELTAS of live_bytes
/// across a window whose allocations it fully owns.
pub fn reset() {
    ALLOC_BYTES.store(0, Ordering::Relaxed);
    ALLOC_COUNT.store(0, Ordering::Relaxed);
    LIVE_BYTES.store(0, Ordering::Relaxed);
}

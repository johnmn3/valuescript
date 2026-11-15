// The recognition fixture in Rust: the C fixture's functions behind `extern "C"`, Rust's own allocator exported as
// alloc / dealloc (no WIT, no wit-bindgen).
use std::ffi::{c_char, CStr, CString};

#[no_mangle]
pub extern "C" fn alloc(n: usize) -> *mut u8 {
    let mut v = Vec::<u8>::with_capacity(n.max(1));
    let p = v.as_mut_ptr();
    std::mem::forget(v);
    p
}

#[no_mangle]
pub unsafe extern "C" fn dealloc(p: *mut u8, n: usize) {
    drop(Vec::from_raw_parts(p, 0, n.max(1)));
}

#[no_mangle]
pub unsafe extern "C" fn shout(s: *const c_char) -> *mut c_char {
    let up = CStr::from_ptr(s).to_bytes().to_ascii_uppercase();
    CString::new(up).unwrap().into_raw()
}

#[no_mangle]
pub unsafe extern "C" fn count_vowels(s: *const c_char) -> i32 {
    CStr::from_ptr(s).to_bytes().iter().filter(|c| b"aeiou".contains(c)).count() as i32
}

#[no_mangle]
pub unsafe extern "C" fn sum_bytes(p: *const u8, n: i32) -> u32 {
    std::slice::from_raw_parts(p, n as usize).iter().map(|&b| b as u32).sum()
}

#[no_mangle]
pub extern "C" fn fib(n: u32) -> u64 {
    let (mut a, mut b) = (0u64, 1u64);
    for _ in 0..n { let t = a.wrapping_add(b); a = b; b = t; }
    a
}

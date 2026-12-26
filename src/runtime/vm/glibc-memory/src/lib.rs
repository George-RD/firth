//! What the Firth VM asks of the allocator of glibc. By default it gives memory back to
//! the system whenever enough of it is free at the end of the heap, and each block of
//! 128 KiB or more when it is freed. Either takes time with the size, in whichever step
//! happens to free the last block, and the pages are then cleared again when they are
//! next used.
#![cfg(all(target_os = "linux", target_env = "gnu"))]

use core::ffi::c_int;

unsafe extern "C" {
    fn mallopt(param: c_int, value: c_int) -> c_int;
    fn malloc_trim(pad: usize) -> c_int;
}

// From `malloc.h` of glibc, where they are part of its interface.
const M_TRIM_THRESHOLD: c_int = -1;
const M_MMAP_THRESHOLD: c_int = -3;
/// The largest threshold that glibc takes: `DEFAULT_MMAP_THRESHOLD_MAX`, which is
/// 512 KiB where a pointer has 32 bits.
const LARGEST_THRESHOLD: c_int = if size_of::<usize>() == 8 {
    32 << 20
} else {
    512 << 10
};

/// `DEFAULT_MMAP_THRESHOLD` and `DEFAULT_TRIM_THRESHOLD`.
const FIRST_THRESHOLD: c_int = 128 << 10;

/// From now on this process keeps the memory that it frees, for its next requests, but
/// for blocks of 32 MiB and more. Gives `false` if the allocator refuses.
pub fn keep_freed() -> bool {
    // SAFETY: `mallopt` takes two numbers and holds the lock of the allocator while it
    // changes them. Any value is allowed: it returns 0 for one that it does not take.
    // A trim threshold of -1, the largest there is, turns trimming off.
    unsafe {
        mallopt(M_TRIM_THRESHOLD, -1) == 1 && mallopt(M_MMAP_THRESHOLD, LARGEST_THRESHOLD) == 1
    }
}

/// From now on this process gives freed memory back as glibc does at first: what is free
/// at the end of the heap, and each block of 128 KiB or more. That is not quite how the
/// process began: glibc raises both by itself until they are first set, and takes other
/// values from the environment (`MALLOC_TRIM_THRESHOLD_`), and has no call that gives them.
/// Gives `false` if the allocator refuses.
pub fn return_freed() -> bool {
    // SAFETY: as in `keep_freed`.
    unsafe {
        mallopt(M_TRIM_THRESHOLD, FIRST_THRESHOLD) == 1
            && mallopt(M_MMAP_THRESHOLD, FIRST_THRESHOLD) == 1
    }
}

/// Gives all pages that hold no block back to the system. Gives `false` if there were
/// none.
pub fn give_back() -> bool {
    // SAFETY: `malloc_trim` takes a number, may be called at any time and from any
    // thread, and leaves every block that is in use as it is.
    unsafe { malloc_trim(0) == 1 }
}

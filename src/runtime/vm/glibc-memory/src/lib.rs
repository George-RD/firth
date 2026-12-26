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
/// for blocks of 32 MiB and more that it asks the system for. Gives `false` if the
/// allocator refuses. No other thread may allocate meanwhile: it could read a setting
/// while it is written. That is for the caller to see to, though the function is safe:
/// the crate that calls it admits no `unsafe` code.
pub fn keep_freed() -> bool {
    // SAFETY: `mallopt` takes two numbers. Any value is allowed: it returns 0 for one
    // that it does not take. No other thread allocates, by the contract above.
    // A trim threshold of -1, the largest there is, turns trimming off.
    unsafe {
        mallopt(M_TRIM_THRESHOLD, -1) == 1 && mallopt(M_MMAP_THRESHOLD, LARGEST_THRESHOLD) == 1
    }
}

/// From now on this process gives freed memory back as glibc does at first: what is free
/// at the end of the heap, and each block of 128 KiB or more. That is not quite how the
/// process began: glibc raises both by itself until they are first set, and takes other
/// values from the environment (`MALLOC_TRIM_THRESHOLD_`), and has no call that gives them.
/// Gives `false` if the allocator refuses. No other thread may allocate meanwhile, as in
/// `keep_freed`.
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

/// The allocator of the system with counts for each thread: of the bytes and the blocks
/// that it has asked for, those that were given back included, and of the blocks that it has
/// given back. For the tests of the VM, which compare them with what the VM counts itself.
#[cfg(feature = "counting")]
pub struct Counting;

#[cfg(feature = "counting")]
std::thread_local! {
    static ASKED: core::cell::Cell<usize> = const { core::cell::Cell::new(0) };
    static ALLOCATED: core::cell::Cell<usize> = const { core::cell::Cell::new(0) };
    static FREED: core::cell::Cell<[usize; 2]> = const { core::cell::Cell::new([0; 2]) };
    static HELD: core::cell::Cell<usize> = const { core::cell::Cell::new(0) };
}

/// What this thread has asked for, if `Counting` is the allocator of the program.
#[cfg(feature = "counting")]
pub fn asked() -> usize {
    ASKED.get()
}

/// The blocks that this thread has asked for. One that was made longer is not counted
/// again, though the allocator may have moved it.
#[cfg(feature = "counting")]
pub fn allocated() -> usize {
    ALLOCATED.get()
}

/// The blocks that this thread has given back: those of less than a kilobyte, and others.
#[cfg(feature = "counting")]
pub fn freed() -> [usize; 2] {
    FREED.get()
}

/// The bytes that this thread has asked for and not given back. It wraps in a thread that
/// gives back what another has asked for.
#[cfg(feature = "counting")]
pub fn held() -> usize {
    HELD.get()
}

// SAFETY: every call is passed to the system's allocator as it came, and what that gives is
// returned as it is. The counts are numbers that need no memory and no destructor.
#[cfg(feature = "counting")]
unsafe impl std::alloc::GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: std::alloc::Layout) -> *mut u8 {
        ASKED.set(ASKED.get().wrapping_add(layout.size()));
        ALLOCATED.set(ALLOCATED.get().wrapping_add(1));
        HELD.set(HELD.get().wrapping_add(layout.size()));
        // SAFETY: the caller keeps the rules of `alloc`, which are the same there.
        unsafe { std::alloc::System.alloc(layout) }
    }

    unsafe fn dealloc(&self, block: *mut u8, layout: std::alloc::Layout) {
        let mut freed = FREED.get();
        let count = &mut freed[usize::from(layout.size() >= 1 << 10)];
        *count = count.wrapping_add(1);
        FREED.set(freed);
        HELD.set(HELD.get().wrapping_sub(layout.size()));
        // SAFETY: the caller's block came from here, and so from the system's allocator.
        unsafe { std::alloc::System.dealloc(block, layout) }
    }

    unsafe fn realloc(&self, block: *mut u8, layout: std::alloc::Layout, size: usize) -> *mut u8 {
        // One that becomes shorter stays where it is.
        if size > layout.size() {
            ASKED.set(ASKED.get().wrapping_add(size));
        }
        HELD.set(HELD.get().wrapping_sub(layout.size()).wrapping_add(size));
        // SAFETY: as for `dealloc`, and the caller keeps the rules for `size`.
        unsafe { std::alloc::System.realloc(block, layout, size) }
    }
}

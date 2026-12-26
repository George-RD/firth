//! What the Firth VM asks of the allocator of glibc. By default it gives memory back to
//! the system whenever enough of it is free at the end of the heap, and each block of
//! 128 KiB or more when it is freed. Either takes time with the size, in whichever step
//! happens to free the last block, and the pages are then cleared again when they are
//! next used.
#![cfg(all(target_os = "linux", target_env = "gnu"))]

use core::ffi::c_int;
#[cfg(feature = "counting")]
use core::ffi::c_void;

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
    static FREED: core::cell::Cell<usize> = const { core::cell::Cell::new(0) };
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

/// The blocks that this thread has given back.
#[cfg(feature = "counting")]
pub fn freed() -> usize {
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
        // SAFETY: the caller keeps the rules of `alloc`, which are the same there.
        let block = unsafe { std::alloc::System.alloc(layout) };
        if !block.is_null() {
            ASKED.set(ASKED.get().wrapping_add(layout.size()));
            ALLOCATED.set(ALLOCATED.get().wrapping_add(1));
            HELD.set(HELD.get().wrapping_add(layout.size()));
        }
        block
    }

    unsafe fn dealloc(&self, block: *mut u8, layout: std::alloc::Layout) {
        FREED.set(FREED.get().wrapping_add(1));
        HELD.set(HELD.get().wrapping_sub(layout.size()));
        // SAFETY: the caller's block came from here, and so from the system's allocator.
        unsafe { std::alloc::System.dealloc(block, layout) }
    }

    unsafe fn realloc(&self, block: *mut u8, layout: std::alloc::Layout, size: usize) -> *mut u8 {
        // SAFETY: as for `dealloc`, and the caller keeps the rules for `size`.
        let moved = unsafe { std::alloc::System.realloc(block, layout, size) };
        if !moved.is_null() {
            // One that becomes shorter stays where it is.
            if size > layout.size() {
                ASKED.set(ASKED.get().wrapping_add(size));
            }
            HELD.set(HELD.get().wrapping_sub(layout.size()).wrapping_add(size));
        }
        moved
    }
}

#[cfg(feature = "counting")]
unsafe extern "C" {
    fn fmemopen(text: *mut u8, size: usize, mode: *const core::ffi::c_char) -> *mut c_void;
    fn setvbuf(file: *mut c_void, buffer: *mut u8, mode: c_int, size: usize) -> c_int;
    fn malloc_info(options: c_int, file: *mut c_void) -> c_int;
    fn rewind(file: *mut c_void);
    fn fclose(file: *mut c_void) -> c_int;
}

/// Asks glibc how many of the blocks that were freed it has not joined. Making one asks for
/// memory, and `blocks` does not, since that could have glibc join them.
#[cfg(feature = "counting")]
pub struct Unjoined {
    file: *mut c_void,
    text: *mut [u8],
}

#[cfg(feature = "counting")]
impl Unjoined {
    /// # Panics
    ///
    /// Where there is no memory for it.
    #[allow(clippy::new_without_default)]
    pub fn new() -> Self {
        const UNBUFFERED: c_int = 2;
        let text = Box::into_raw(vec![0_u8; 1 << 18].into_boxed_slice());
        // SAFETY: the text lives until `drop` has closed the file.
        let file = unsafe { fmemopen(text.cast(), text.len(), c"w".as_ptr()) };
        assert!(!file.is_null(), "no file in memory");
        // SAFETY: the file is open, and nothing was written to it yet.
        unsafe { setvbuf(file, core::ptr::null_mut(), UNBUFFERED, 0) };
        Self { file, text }
    }

    /// The small ones that are to be joined with what lies beside them, and those that are
    /// not in the list of their size yet, in all the arenas of the process.
    ///
    /// # Panics
    ///
    /// Where glibc does not say it as the versions do that this was written for.
    pub fn blocks(&self) -> [usize; 2] {
        // SAFETY: the file is open, and only this value uses it and the text, which are
        // both borrowed for these calls alone. The last writes what the file has so far.
        let text = unsafe {
            rewind(self.file);
            assert_eq!(malloc_info(0, self.file), 0, "malloc_info");
            &*self.text
        };
        let end = text.iter().position(|byte| *byte == 0);
        let text = core::str::from_utf8(&text[..end.expect("an end")]).expect("ASCII");
        let end = text.find("</malloc>").expect("all of it");
        let count = |line: &str| -> usize {
            let (_, count) = line.split_once("count=\"").expect("a count");
            let (count, _) = count.split_once('"').expect("its end");
            count.parse().expect("a number")
        };
        let lines = || text[..end].lines().map(str::trim);
        // Each arena has one, and the last is the sum.
        let small = lines().rfind(|line| line.starts_with("<total type=\"fast\""));
        let unsorted = lines().filter(|line| line.starts_with("<unsorted "));
        [small.map(count).expect("a sum"), unsorted.map(count).sum()]
    }
}

#[cfg(feature = "counting")]
impl Drop for Unjoined {
    fn drop(&mut self) {
        // SAFETY: the file is open and is closed once, and the text, which came from a box,
        // is used by nothing after that.
        unsafe {
            fclose(self.file);
            drop(Box::from_raw(self.text));
        }
    }
}

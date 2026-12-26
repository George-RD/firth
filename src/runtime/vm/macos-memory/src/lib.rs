//! What the memory limit of the VM needs to know on macOS: two things the system says
//! about memory, both by calls that only read, and how much the VM itself has allocated.
#![cfg(target_os = "macos")]

use std::alloc::{GlobalAlloc, Layout, System};
use std::sync::atomic::{AtomicU64, Ordering::Relaxed};

static ALLOCATED: AtomicU64 = AtomicU64::new(0);

/// The bytes that are allocated now, if `Counting` is the allocator of the program,
/// and 0 if not. `held` misses some of them: the allocator gives the pages of freed
/// blocks back with `MADV_FREE_REUSABLE`, and does not say so when it uses them
/// again, so the kernel does not charge them to the process again.
#[must_use]
pub fn allocated() -> u64 {
    ALLOCATED.load(Relaxed)
}

/// The system's allocator, with a count of the bytes that are allocated.
pub struct Counting;

/// The most that the allocator puts beside other blocks in a page.
const SMALL: usize = 32 << 10;
/// The pages of Apple silicon. Those of Intel are 4 KiB, for which this is too much
/// and never too little.
const PAGE: u64 = 16 << 10;

/// What a block of `size` bytes takes: multiples of 16 bytes, or more, and for one
/// that is not small whole pages.
fn counted(size: usize) -> u64 {
    (size as u64).next_multiple_of(if size > SMALL { PAGE } else { 16 })
}

// SAFETY: every call is passed to the system's allocator as it came, and what that
// gives is returned as it is. The count touches no memory but its own, and does not
// allocate or panic: a size is at most `isize::MAX`.
unsafe impl GlobalAlloc for Counting {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        // SAFETY: the caller keeps the rules of `alloc`, which are the same there.
        let block = unsafe { System.alloc(layout) };
        if !block.is_null() {
            ALLOCATED.fetch_add(counted(layout.size()), Relaxed);
        }
        block
    }

    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        // SAFETY: as for `alloc`.
        let block = unsafe { System.alloc_zeroed(layout) };
        if !block.is_null() {
            ALLOCATED.fetch_add(counted(layout.size()), Relaxed);
        }
        block
    }

    unsafe fn dealloc(&self, block: *mut u8, layout: Layout) {
        // SAFETY: the caller's block came from here, and so from the system's allocator.
        unsafe { System.dealloc(block, layout) };
        ALLOCATED.fetch_sub(counted(layout.size()), Relaxed);
    }

    unsafe fn realloc(&self, block: *mut u8, layout: Layout, size: usize) -> *mut u8 {
        // SAFETY: as for `dealloc`, and the caller keeps the rules for `size`.
        let moved = unsafe { System.realloc(block, layout, size) };
        if !moved.is_null() {
            ALLOCATED.fetch_add(counted(size), Relaxed);
            ALLOCATED.fetch_sub(counted(layout.size()), Relaxed);
        }
        moved
    }
}

/// The real memory of this process in bytes, its "footprint": what it has
/// written to and not given back, compressed or swapped out memory included. It
/// misses memory that was given back and is used again (`allocated`).
#[must_use]
pub fn held() -> Option<u64> {
    // SAFETY: `rusage_info_v0` is integers only, for which zero is a value.
    let mut usage: libc::rusage_info_v0 = unsafe { std::mem::zeroed() };
    // SAFETY: for `RUSAGE_INFO_V0` the kernel writes one `rusage_info_v0`, and
    // `usage` is one, borrowed for the call alone.
    let status = unsafe {
        libc::proc_pid_rusage(
            libc::getpid(),
            libc::RUSAGE_INFO_V0,
            (&raw mut usage).cast(),
        )
    };
    (status == 0).then_some(usage.ri_phys_footprint)
}

/// The page faults of this process until now: those that needed nothing from a disk, and
/// those that did.
#[cfg(feature = "faults")]
#[must_use]
pub fn faults() -> [u64; 2] {
    // SAFETY: `rusage` is integers only, for which zero is a value.
    let mut usage: libc::rusage = unsafe { std::mem::zeroed() };
    // SAFETY: the kernel writes one `rusage`, and `usage` is one, borrowed for the call
    // alone. It cannot fail for this process; the counts would stay 0.
    unsafe { libc::getrusage(libc::RUSAGE_SELF, &raw mut usage) };
    [usage.ru_minflt, usage.ru_majflt].map(|count| u64::try_from(count).unwrap_or(0))
}

/// The memory in bytes that nobody uses, or that the kernel can take back without
/// compressing it or writing it out: free pages, those of files and purgeable
/// ones. The kernel may answer with numbers up to about a second old.
// `libc` marks `mach_host_self` deprecated in favour of another crate, which
// would be one more to trust for the same call.
#[allow(deprecated)]
#[must_use]
pub fn free() -> Option<u64> {
    // SAFETY: `vm_statistics64` is integers only, for which zero is a value.
    let mut pages: libc::vm_statistics64 = unsafe { std::mem::zeroed() };
    let mut count = libc::HOST_VM_INFO64_COUNT;
    // SAFETY: the kernel writes at most `count` integers, which is the size of
    // `pages`, and then how many it wrote to `count`; both are borrowed for the
    // call alone.
    let status = unsafe {
        libc::host_statistics64(
            libc::mach_host_self(),
            libc::HOST_VM_INFO64,
            (&raw mut pages).cast(),
            &raw mut count,
        )
    };
    if status != libc::KERN_SUCCESS {
        return None;
    }
    // The speculative pages hold files, and are counted with those.
    let free = u64::from(pages.free_count).saturating_sub(pages.speculative_count.into())
        + u64::from(pages.external_page_count)
        + u64::from(pages.purgeable_count);
    // SAFETY: `sysconf` takes any number and touches no memory of ours.
    let page = unsafe { libc::sysconf(libc::_SC_PAGESIZE) };
    free.checked_mul(u64::try_from(page).ok()?)
}

#[cfg(test)]
mod tests {
    use std::alloc::{GlobalAlloc, Layout};

    /// Every call in turn. The tests of this crate use the system's allocator, so
    /// nothing else is counted.
    #[test]
    fn what_is_allocated_is_counted_and_given_back() {
        let layout = Layout::from_size_align(1000, 8).expect("a layout");
        let larger = Layout::from_size_align(5000, 8).expect("a layout");
        // SAFETY: each block is used with the layout it has, and freed once.
        unsafe {
            let first = super::Counting.alloc(layout);
            assert_eq!(super::allocated(), 1008);
            let second = super::Counting.alloc_zeroed(layout);
            assert_eq!(super::allocated(), 2016);
            let first = super::Counting.realloc(first, layout, 5000);
            assert_eq!(super::allocated(), 1008 + 5008);
            super::Counting.dealloc(second, layout);
            assert_eq!(super::allocated(), 5008);
            super::Counting.dealloc(first, larger);
            assert_eq!(super::allocated(), 0);
            // Of the larger ones each takes pages of its own.
            let pages = Layout::from_size_align(33_000, 8).expect("a layout");
            let first = super::Counting.alloc(pages);
            assert_eq!(super::allocated(), 3 * 16_384);
            let first = super::Counting.realloc(first, pages, 32_768);
            assert_eq!(super::allocated(), 32_768);
            let small = Layout::from_size_align(32_768, 8).expect("a layout");
            let first = super::Counting.realloc(first, small, 49_153);
            assert_eq!(super::allocated(), 4 * 16_384);
            let pages = Layout::from_size_align(49_153, 8).expect("a layout");
            super::Counting.dealloc(first, pages);
        }
        assert_eq!(super::allocated(), 0);
    }

    #[test]
    fn what_is_held_follows_what_is_written() {
        const SIZE: usize = 256 << 20;
        let before = super::held().expect("the footprint");
        let written = std::hint::black_box(vec![1u8; SIZE]);
        let with = super::held().expect("the footprint");
        drop(written);
        let taken = with - before;
        assert!(
            taken >= SIZE as u64 && taken < (SIZE + (64 << 20)) as u64,
            "{taken}"
        );
    }

    #[test]
    fn free_memory_is_less_than_the_machine_has() {
        let free = super::free().expect("the free memory");
        let said = std::process::Command::new("/usr/sbin/sysctl")
            .args(["-n", "hw.memsize"])
            .output()
            .expect("sysctl starts");
        let machine = String::from_utf8(said.stdout).expect("text");
        let machine: u64 = machine.trim().parse().expect("a number");
        assert!(free > 64 << 20 && free < machine, "{free} of {machine}");
    }
}

//! What the memory limit of the VM needs to know on macOS: two things the system says
//! about memory, both by calls that only read, and how much the VM itself has allocated.
#![cfg(target_os = "macos")]

use std::alloc::{GlobalAlloc, Layout, System};
use std::mem::{ManuallyDrop, MaybeUninit};
use std::sync::atomic::{AtomicU64, Ordering::Relaxed};

static ALLOCATED: AtomicU64 = AtomicU64::new(0);
/// What of the allocated blocks has gone back to the system (`Block`).
static GIVEN_BACK: AtomicU64 = AtomicU64::new(0);

/// The bytes that are allocated now, if `Counting` is the allocator of the program,
/// and 0 if not. `held` misses some of them: the allocator gives the pages of freed
/// blocks back with `MADV_FREE_REUSABLE`, and does not say so when it uses them
/// again, so the kernel does not charge them to the process again.
#[must_use]
pub fn allocated() -> u64 {
    ALLOCATED
        .load(Relaxed)
        .saturating_sub(GIVEN_BACK.load(Relaxed))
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

/// The longest text that goes in one piece. The allocator may put a shorter one beside
/// others, and gives a longer one pages of its own, whatever memory the machine has.
const AT_ONCE: usize = 8 << 20;

/// The block of a text that nobody reads any more, of which the end can be given back. Its
/// items are the bytes that are not, and the rest of its room holds none.
pub struct Block(Vec<MaybeUninit<u8>>);

impl Block {
    #[must_use]
    pub fn of(text: Vec<u8>) -> Self {
        let mut text = ManuallyDrop::new(text);
        let room = text.capacity();
        // SAFETY: the block belongs to `text`, which is not used again. Both items have one
        // layout, so it is freed as it was made, and an item that need not be initialised
        // may be any byte of it.
        Self(unsafe { Vec::from_raw_parts(text.as_mut_ptr().cast(), room, room) })
    }

    /// The bytes that are not given back.
    #[must_use]
    pub fn left(&self) -> usize {
        self.0.len()
    }

    /// Gives the pages of the last `size` bytes back to the system, or says that the block
    /// has to go at once. The block keeps its place. `realloc` does not do this: it gives
    /// nothing back of a block that it makes shorter by less than half, and copies what is
    /// left of one that it moves to a place for shorter ones.
    pub fn give_back(&mut self, size: usize) -> bool {
        if self.0.capacity() <= AT_ONCE {
            return false;
        }
        let end = self.first_given(self.left());
        self.0.truncate(self.left().saturating_sub(size));
        let first = self.first_given(self.left());
        if first == end {
            return true;
        }
        // `drop` takes this for given, whatever the kernel answers.
        GIVEN_BACK.fetch_add((end - first) as u64, Relaxed);
        // SAFETY: `first` and `end` are ends of pages inside the block, or its end where it
        // is not one, in which case `end` is the last before it (`first_given`). The bytes
        // between them are no items any more, and are borrowed from the owner of the block.
        // New pages take their place at once, readable and writable as they were. Where the
        // kernel refuses, the old ones stay.
        let pages = unsafe {
            libc::mmap(
                self.0.as_mut_ptr().add(first).cast(),
                end - first,
                libc::PROT_READ | libc::PROT_WRITE,
                libc::MAP_FIXED | libc::MAP_PRIVATE | libc::MAP_ANON,
                -1,
                0,
            )
        };
        pages != libc::MAP_FAILED
    }

    /// Where the first page begins that holds none of the first `left` bytes, counted from
    /// the start of the block. It is at most where the last page ends that is all in it.
    fn first_given(&self, left: usize) -> usize {
        // SAFETY: `sysconf` takes any number and touches no memory of ours.
        let page = unsafe { libc::sysconf(libc::_SC_PAGESIZE) };
        let page = usize::try_from(page).unwrap_or(16 << 10);
        let start = self.0.as_ptr().addr();
        let last = (start + self.0.capacity()) / page * page;
        (start + left).next_multiple_of(page).min(last) - start
    }
}

impl Drop for Block {
    fn drop(&mut self) {
        let given = self.first_given(self.0.capacity()) - self.first_given(self.left());
        drop(std::mem::take(&mut self.0));
        GIVEN_BACK.fetch_sub(given as u64, Relaxed);
    }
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
    use std::sync::{Mutex, PoisonError};

    /// The counts and the footprint are those of the process, so these tests take turns.
    static TURN: Mutex<()> = Mutex::new(());

    /// Every call in turn. The tests of this crate use the system's allocator, so
    /// nothing else is counted.
    #[test]
    fn what_is_allocated_is_counted_and_given_back() {
        let _turn = TURN.lock().unwrap_or_else(PoisonError::into_inner);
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
        let _turn = TURN.lock().unwrap_or_else(PoisonError::into_inner);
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

    /// The end of a text goes in pieces, one that ends inside a page too. `realloc`
    /// would hold all of the block here, since more than half of it is left.
    #[test]
    fn a_text_goes_from_its_end_on_and_keeps_its_place() {
        let _turn = TURN.lock().unwrap_or_else(PoisonError::into_inner);
        const SIZE: usize = 256 << 20;
        let before = super::held().expect("the footprint");
        let mut block = super::Block::of(vec![1u8; SIZE]);
        let place = block.0.as_ptr();
        for size in [100_000, SIZE / 4 - 100_000, 5, 16_384, SIZE / 8 - 16_389] {
            assert!(block.give_back(size));
        }
        assert_eq!((block.left(), block.0.as_ptr()), (SIZE / 8 * 5, place));
        // The block began at a page, as all of its length do.
        let given = super::GIVEN_BACK.load(super::Relaxed);
        assert_eq!(given, SIZE as u64 / 8 * 3);
        let taken = super::held().expect("the footprint") - before;
        assert!(
            taken < (SIZE / 8 * 5 + (32 << 20)) as u64,
            "{taken} are held"
        );
        // SAFETY: what is left was written before.
        let kept = |byte: &std::mem::MaybeUninit<u8>| unsafe { byte.assume_init() } == 1;
        assert!(block.0.iter().all(kept));
        drop(block);
        assert_eq!(super::GIVEN_BACK.load(super::Relaxed), 0);
        let mut short = super::Block::of(vec![1u8; super::AT_ONCE]);
        assert!(!short.give_back(100_000));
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

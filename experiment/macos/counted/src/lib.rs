//! An allocator that counts what is held and refuses what would pass a limit.
#![no_std]
extern crate std;
use core::sync::atomic::{AtomicUsize, Ordering::Relaxed};
use std::alloc::{GlobalAlloc, Layout, System};

pub struct Counted {
    held: AtomicUsize,
    limit: AtomicUsize,
    most: AtomicUsize,
}

#[cfg(all(feature = "good", target_os = "macos"))]
#[inline]
fn charge(size: usize) -> usize {
    unsafe extern "C" {
        fn malloc_good_size(size: usize) -> usize;
    }
    // SAFETY: it only computes.
    unsafe { malloc_good_size(size) }
}

#[cfg(feature = "raw")]
#[inline]
fn charge(size: usize) -> usize {
    size
}

#[cfg(not(any(feature = "raw", all(feature = "good", target_os = "macos"))))]
#[inline]
fn charge(size: usize) -> usize {
    let whole = size.saturating_add(23) & !15;
    if whole < 32 { 32 } else { whole }
}

impl Counted {
    #[allow(clippy::new_without_default)]
    pub const fn new() -> Self {
        Self {
            held: AtomicUsize::new(0),
            limit: AtomicUsize::new(usize::MAX),
            most: AtomicUsize::new(0),
        }
    }
    pub fn set_limit(&self, bytes: usize) {
        self.limit.store(bytes, Relaxed);
    }
    pub fn held(&self) -> usize {
        self.held.load(Relaxed)
    }
    pub fn most(&self) -> usize {
        self.most.load(Relaxed)
    }
    #[inline]
    fn take(&self, bytes: usize) -> bool {
        #[cfg(feature = "atomic")]
        let now = self.held.fetch_add(bytes, Relaxed).saturating_add(bytes);
        #[cfg(not(feature = "atomic"))]
        let now = self.held.load(Relaxed).saturating_add(bytes);
        if now > self.limit.load(Relaxed) {
            #[cfg(feature = "atomic")]
            self.held.fetch_sub(bytes, Relaxed);
            return false;
        }
        #[cfg(not(feature = "atomic"))]
        self.held.store(now, Relaxed);
        #[cfg(feature = "most")]
        if now > self.most.load(Relaxed) {
            self.most.store(now, Relaxed);
        }
        true
    }
    #[inline]
    fn give(&self, bytes: usize) {
        #[cfg(feature = "atomic")]
        self.held.fetch_sub(bytes, Relaxed);
        #[cfg(not(feature = "atomic"))]
        self.held
            .store(self.held.load(Relaxed).wrapping_sub(bytes), Relaxed);
    }
}

// SAFETY: every call goes to `System` unchanged; a refusal is a null pointer.
unsafe impl GlobalAlloc for Counted {
    #[inline]
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let bytes = charge(layout.size());
        if !self.take(bytes) {
            return core::ptr::null_mut();
        }
        let block = unsafe { System.alloc(layout) };
        if block.is_null() {
            self.give(bytes);
        }
        block
    }
    #[inline]
    unsafe fn alloc_zeroed(&self, layout: Layout) -> *mut u8 {
        let bytes = charge(layout.size());
        if !self.take(bytes) {
            return core::ptr::null_mut();
        }
        let block = unsafe { System.alloc_zeroed(layout) };
        if block.is_null() {
            self.give(bytes);
        }
        block
    }
    #[inline]
    unsafe fn dealloc(&self, block: *mut u8, layout: Layout) {
        unsafe { System.dealloc(block, layout) };
        self.give(charge(layout.size()));
    }
    #[inline]
    unsafe fn realloc(&self, block: *mut u8, layout: Layout, size: usize) -> *mut u8 {
        let (old, new) = (charge(layout.size()), charge(size));
        if new > old && !self.take(new - old) {
            return core::ptr::null_mut();
        }
        let moved = unsafe { System.realloc(block, layout, size) };
        if moved.is_null() {
            if new > old {
                self.give(new - old);
            }
        } else if new < old {
            self.give(old - new);
        }
        moved
    }
}

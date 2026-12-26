//! The time of each step of a run, for `examples/step_times`. Only with the feature
//! `steptime`: reading the clock twice takes longer than most steps.

use alloc::vec::Vec;
use core::cell::{Cell, RefCell};

use crate::{DEFECT, Defect};

/// A step that took long.
#[derive(Debug, Clone, Copy)]
pub struct Slow {
    pub step: u64,
    /// `push`, `set`, `at`, another primitive, `drop`, `pause` or `other`.
    pub kind: &'static str,
    pub nanoseconds: u64,
}

/// The room for them, which is made before the run, so that the log is no part of it.
const MOST: usize = 1 << 18;

/// A defect to show that the measurement finds it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Planted {
    /// A sequence is one block, which doubles when it is full.
    Doubling,
    /// What is dropped is freed at once.
    FreedAtOnce,
    /// The allocator joins the small blocks that were freed when it sees fit.
    Unjoined,
    /// The same for those that single steps free.
    UnjoinedAtPause,
}

std::thread_local! {
    static LOG: RefCell<Vec<Slow>> = const { RefCell::new(Vec::new()) };
    static LEAST: Cell<u64> = const { Cell::new(0) };
}

/// Starts the log of this thread of the steps that take `least` nanoseconds or more, for
/// runs with the defect in them, if there is one.
pub fn start(planted: Option<Planted>, least: u64) {
    LEAST.set(least);
    DEFECT.set(planted.map(|planted| match planted {
        Planted::Doubling => Defect::Doubles,
        Planted::FreedAtOnce => Defect::FreesAtOnce,
        Planted::Unjoined => Defect::NeverJoins,
        Planted::UnjoinedAtPause => Defect::PauseNeverJoins,
    }));
    LOG.with(|log| {
        let mut log = log.borrow_mut();
        log.clear();
        log.reserve_exact(MOST);
    });
}

/// What was noted.
///
/// # Panics
///
/// Where the log was full, since the slowest step may be missing.
pub fn take() -> Vec<Slow> {
    let log = LOG.with(RefCell::take);
    assert!(log.len() < MOST, "too many slow steps");
    log
}

pub(crate) fn note(step: u64, kind: &'static str, clock: std::time::Instant) {
    let nanoseconds = clock.elapsed().as_nanos() as u64;
    if nanoseconds >= LEAST.get() {
        LOG.with(|log| {
            let mut log = log.borrow_mut();
            if log.len() < log.capacity() {
                log.push(Slow {
                    step,
                    kind,
                    nanoseconds,
                });
            }
        });
    }
}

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
    /// The page faults in it, minor and major, if `watch` was called.
    pub faults: [u64; 2],
}

/// Gives the page faults of the process until now, minor and major.
pub type Faults = fn() -> [u64; 2];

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
}

std::thread_local! {
    static LOG: RefCell<Vec<Slow>> = const { RefCell::new(Vec::new()) };
    static LEAST: Cell<u64> = const { Cell::new(0) };
    static WATCH: Cell<Option<Faults>> = const { Cell::new(None) };
}

/// From now on each `at` and `set` of this thread is noted, however short, with what `faults`
/// gives after it less what it gave before.
pub fn watch(faults: Faults) {
    WATCH.set(Some(faults));
}

/// The page faults until now, before a step that is watched.
pub(crate) fn faults(kind: &str) -> Option<[u64; 2]> {
    let read = WATCH.get()?;
    matches!(kind, "at" | "set").then(read)
}

/// Starts the log of this thread of the steps that take `least` nanoseconds or more, for
/// runs with the defect in them, if there is one.
pub fn start(planted: Option<Planted>, least: u64) {
    LEAST.set(least);
    DEFECT.set(planted.map(|planted| match planted {
        Planted::Doubling => Defect::Doubles,
        Planted::FreedAtOnce => Defect::FreesAtOnce,
        Planted::Unjoined => Defect::NeverJoins,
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

pub(crate) fn note(
    step: u64,
    kind: &'static str,
    clock: std::time::Instant,
    before: Option<[u64; 2]>,
) {
    let nanoseconds = clock.elapsed().as_nanos() as u64;
    let freed = FREED.replace(0);
    if kind == "set" && before.is_some() {
        IN_SET.set(freed);
    }
    if nanoseconds >= LEAST.get() || before.is_some() {
        let faults = before.and_then(|before| {
            let after = faults(kind)?;
            Some([after[0] - before[0], after[1] - before[1]])
        });
        LOG.with(|log| {
            let mut log = log.borrow_mut();
            if log.len() < log.capacity() {
                log.push(Slow {
                    step,
                    kind,
                    nanoseconds,
                    faults: faults.unwrap_or_default(),
                });
            }
        });
    }
}

std::thread_local! {
    static FREED: Cell<u64> = const { Cell::new(0) };
    static IN_SET: Cell<u64> = const { Cell::new(0) };
    static LAPS: Cell<[(&'static str, u64, u64); 3]> = const { Cell::new([("", 0, 0); 3]) };
}

/// Adds the time that freeing took.
pub(crate) fn freed(clock: std::time::Instant) {
    FREED.set(FREED.get() + clock.elapsed().as_nanos() as u64);
}

/// The parts of the last `seq.set` that went through its handler.
pub(crate) struct Lap {
    clock: std::time::Instant,
    freed: u64,
    at: usize,
}

impl Lap {
    pub(crate) fn start() -> Self {
        Self {
            clock: std::time::Instant::now(),
            freed: FREED.get(),
            at: 0,
        }
    }

    pub(crate) fn end(&mut self, name: &'static str) {
        let took = self.clock.elapsed().as_nanos() as u64;
        let freed = FREED.get() - self.freed;
        let mut laps = LAPS.get();
        laps[self.at] = (name, freed, took - freed);
        LAPS.set(laps);
        *self = Self {
            at: self.at + 1,
            ..Self::start()
        };
    }
}

/// All the freeing of the last `set` that was watched.
pub fn freed_in_set() -> u64 {
    IN_SET.get()
}

/// Their names, the nanoseconds of the freeing in each, and those of the rest of it.
pub fn laps() -> [(&'static str, u64, u64); 3] {
    LAPS.get()
}

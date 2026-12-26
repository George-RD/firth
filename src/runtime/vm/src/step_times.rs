//! The time of each step of a run, for `examples/step_times`. Only with the feature
//! `steptime`: reading the clock twice takes longer than most steps.

use alloc::vec::Vec;
use core::cell::{Cell, RefCell};

use crate::{DEFECT, Defect};

/// A step that took long.
#[derive(Debug, Clone, Copy)]
pub struct Slow {
    pub step: u64,
    /// `push`, `set`, `at`, another primitive, `drop`, `pause` or `other`, or `text` for a
    /// `drop` that freed the whole of a long text where texts do not go in pieces.
    pub kind: &'static str,
    pub nanoseconds: u64,
    /// The page faults in it, minor and major, if `watch` was called.
    pub faults: [u64; 2],
}

/// Gives the page faults of the process until now, minor and major.
pub type Faults = fn() -> [u64; 2];

/// Whether a long text that is dropped goes in pieces, or in one step that takes time with
/// its size.
pub const TEXT_IN_PIECES: bool = crate::TEXT_IN_PIECES;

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
    static TEXT_FREED: Cell<bool> = const { Cell::new(false) };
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

/// Marks the running step as one that freed the whole of a long text.
pub(crate) fn text_freed() {
    TEXT_FREED.set(true);
}

pub(crate) fn note(
    step: u64,
    kind: &'static str,
    clock: std::time::Instant,
    before: Option<[u64; 2]>,
) {
    let nanoseconds = clock.elapsed().as_nanos() as u64;
    let kind = match kind {
        "drop" if TEXT_FREED.take() => "text",
        _ => {
            TEXT_FREED.set(false);
            kind
        }
    };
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

//! What the first write to a row that dropped rows held does to memory, in plain Rust
//! without the VM: as many blocks of the same sizes, made in the same order and left alone
//! for as long, and then as many of them touched, in the same places. If its time grows with
//! the size as that of the VM does, the growth is that of the machine's memory.
//!
//! The counts are those of `the_first_write_to_a_row_that_garbage_holds_does_a_fixed_amount_\
//! of_work` in `src/tests_chunks.rs`.

use std::hint::black_box;
use std::rc::Rc;
use std::time::Instant;

use firth_vm::step_times::Faults;

/// A row of one integer: a counted block of 64 bytes, and a list with room for 4.
struct Row {
    items: Vec<i64>,
    _more: [u64; 3],
}

/// 16 bytes, as an item of a sequence of rows takes, and as a reference in a branch.
struct Wide<T> {
    to: Option<T>,
    _more: u64,
}

impl<T: Clone> Clone for Wide<T> {
    fn clone(&self) -> Self {
        wide(self.to.clone())
    }
}

fn wide<T>(to: Option<T>) -> Wide<T> {
    Wide { to, _more: 0 }
}

type Leaf = [i64; 1 << 10];
type Branch = [Wide<Rc<Leaf>>; 128];

/// Rows in blocks of 256.
fn rows(n: usize, blocks: &mut Vec<Rc<Vec<Wide<Rc<Row>>>>>) {
    for start in (0..n).step_by(256) {
        let mut block = Vec::with_capacity(256);
        for item in start..n.min(start + 256) {
            let mut items = Vec::with_capacity(4);
            items.push(item as i64);
            let row = Row {
                items,
                _more: [0; 3],
            };
            block.push(wide(Some(Rc::new(row))));
        }
        blocks.push(Rc::new(block));
    }
}

/// Lets go of the last `count` rows.
fn free(count: usize, blocks: &mut Vec<Rc<Vec<Wide<Rc<Row>>>>>) {
    for _ in 0..count {
        let block = blocks.last_mut().and_then(Rc::get_mut).expect("a block");
        let row = block.pop().and_then(|row| row.to).expect("a row");
        black_box(row.items[0]);
        drop(row);
        if block.is_empty() {
            blocks.pop();
        }
    }
}

/// The parts of the two steps, each with its nanoseconds and page faults.
pub fn run(n: usize, faults: Faults) -> Vec<(&'static str, u64, [u64; 2])> {
    let mut blocks = Vec::new();
    rows(n + 300, &mut blocks);
    // The last block of the row is in no branch.
    let leaves = n / 1024 - 1;
    let mut branches: Vec<Rc<Branch>> = Vec::new();
    for at in 0..leaves {
        let leaf = Rc::new([at as i64; 1 << 10]);
        if at % 128 == 0 {
            branches.push(Rc::new([const { Wide { to: None, _more: 0 } }; 128]));
        }
        let branch = branches.last_mut().and_then(Rc::get_mut).expect("a branch");
        branch[at % 128] = wide(Some(leaf));
    }
    // The root of a short row has its leaves, and that of a longer one its branches.
    let short = branches.len() == 1;
    let few: Vec<Wide<Rc<Leaf>>> = if short {
        branches[0].iter().take(leaves).cloned().collect()
    } else {
        Vec::new()
    };
    let last = vec![7_i64; 1 << 10];
    rows(n, &mut blocks);

    let mut times = Vec::new();
    let mut time = |name, work: &mut dyn FnMut()| {
        let before = faults();
        let clock = Instant::now();
        work();
        let nanoseconds = clock.elapsed().as_nanos() as u64;
        let after = faults();
        times.push((name, nanoseconds, [0, 1].map(|at| after[at] - before[at])));
    };
    time("at", &mut || {
        black_box(
            blocks[(n + 300) / 256][0]
                .to
                .as_ref()
                .map(|row| row.items[0]),
        );
        free(256, &mut blocks);
    });
    let (mut root, mut few_copied) = (Vec::new(), Vec::new());
    let mut branch = None;
    let mut copies = None;
    time("set: rows freed", &mut || {
        free(if short { 1_542 } else { 1_799 }, &mut blocks);
    });
    // Here glibc joins the small blocks that were freed.
    let mut copy = Vec::new();
    time("set: a block asked for", &mut || {
        copy = Vec::with_capacity(1 << 10);
        black_box(&mut copy);
    });
    time("set: references copied", &mut || {
        if short {
            few_copied = few.clone();
        } else {
            root = branches
                .iter()
                .map(|to| wide(Some(Rc::clone(to))))
                .collect();
            branch = Some(Rc::new((*branches[0]).clone()));
        }
    });
    time("set: blocks copied", &mut || {
        let mut leaf = branches[0][0].to.clone().expect("a leaf");
        Rc::make_mut(&mut leaf)[7] = 9;
        copy.extend_from_slice(&last);
        copies = Some(leaf);
    });
    black_box((&root, &few_copied, &branch, &copies, &copy));
    let set = times[1..].iter().fold((0, [0; 2]), |sum, part| {
        (sum.0 + part.1, [0, 1].map(|at| sum.1[at] + part.2[at]))
    });
    times.push(("set", set.0, set.1));
    times
}

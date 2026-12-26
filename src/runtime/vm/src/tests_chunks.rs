// The blocks of a sequence (`chunks.rs`) and what waits to be freed (`garbage.rs`).
// Expected values and bounds are worked out by hand.

/// Runs `test` with a defect in this thread.
fn with_defect<T>(defect: Defect, test: impl FnOnce() -> T) -> T {
    DEFECT.set(Some(defect));
    let result = test();
    DEFECT.set(None);
    result
}

/// Whether `test` fails.
fn fails(test: impl FnOnce()) -> bool {
    std::panic::catch_unwind(core::panic::AssertUnwindSafe(test)).is_err()
}

fn nothing_waits() -> bool {
    !waits()
        && RUNS.get() == 0
        && WAITING.with(|waiting| {
            let list = waiting.replace(core::mem::ManuallyDrop::new(Waiting::new()));
            let empty = list.is_empty();
            waiting.set(list);
            empty
        })
}

fn numbered(n: usize) -> ProdSlot {
    ProdSlot::Text(Rc::new(TextBytes(n.to_string().into_bytes())))
}

fn number_of(slot: &ProdSlot) -> usize {
    let ProdSlot::Text(bytes) = slot else {
        return usize::MAX;
    };
    let digits = core::str::from_utf8(bytes).expect("digits");
    digits.parse().expect("a number")
}

struct Random(u64);

impl Random {
    fn below(&mut self, n: usize) -> usize {
        self.0 ^= self.0 << 13;
        self.0 ^= self.0 >> 7;
        self.0 ^= self.0 << 17;
        (self.0 % (n as u64).max(1)) as usize
    }

    /// Two places up to `n`, in order: anywhere, or near an end or the edge of a leaf.
    fn range(&mut self, n: usize, leaf: usize) -> (usize, usize) {
        let near = self.below(n.min(3) + 1);
        let kind = self.below(5);
        let mut edge = || (self.below(n / leaf + 1) * leaf + self.below(7)).saturating_sub(3);
        let (one, other) = match kind {
            0 => (self.below(n + 1), self.below(n + 1)),
            1 => (0, n - near),
            2 => (near, n),
            // Both in the first leaf, where an earlier cut may have left a start.
            3 => (self.below(leaf).min(n), self.below(leaf).min(n)),
            _ => (edge().min(n), edge().min(n)),
        };
        (one.min(other), one.max(other))
    }
}

/// Whether a sequence hides at most one place for 16 items, and its tree has no level
/// that it does not need.
fn is_trim<T: Cell>(items: &Chunks<T>) -> bool {
    let Chunks::Far(far) = items else {
        return true;
    };
    (far.start & (Far::<T>::LEAF - 1)) * 16 <= far.len()
        && (far.root.len() > 1 || far.shift == T::LEAF_BITS)
}

/// Random operations on a few sequences that share blocks, each with a vector of
/// numbers below `values` that says what is in it.
fn agrees_with_vectors<T: Cell>(
    seed: u64,
    values: usize,
    make: fn(usize) -> T,
    read: fn(&T) -> usize,
) {
    let leaf = Chunks::<T>::LEAF;
    let mut random = Random(seed);
    let mut all: Vec<(Chunks<T>, Vec<usize>)> = vec![(Chunks::new(), Vec::new())];
    let _deferring = Deferring::start();
    for round in 0..1_200 {
        let at = random.below(all.len());
        let length = all[at].1.len();
        match random.below(9) {
            0..=2 if length < 40 * leaf => {
                let count = [1, 3, leaf - 1, leaf, leaf + 1, 3 * leaf + 7][random.below(6)];
                let more: Vec<usize> = (0..count).map(|_| random.below(values)).collect();
                let (items, model) = &mut all[at];
                if random.below(2) == 0 {
                    items.grow(count).expect("memory");
                    let more: Vec<T> = more.iter().copied().map(make).collect();
                    items.extend(&more, &[], 0);
                } else {
                    for &number in &more {
                        items.grow(1).expect("memory");
                        items.push(make(number));
                    }
                }
                model.extend(more);
            }
            3 | 4 if length > 0 => {
                let (items, model) = &mut all[at];
                for _ in 0..20 {
                    let (place, number) = (random.below(length), random.below(values));
                    items.write_room(place).expect("memory");
                    *items.get_mut(place).expect("inside").0 = make(number);
                    model[place] = number;
                }
            }
            5 => {
                let (start, end) = random.range(length, leaf);
                let (items, model) = &mut all[at];
                items.cut_room(start, end).expect("memory");
                items.cut(start, end);
                *model = model[start..end].to_vec();
            }
            6 => {
                let (start, end) = random.range(length, leaf);
                // Sometimes a whole number of leaves, so that the last block is full.
                let whole = leaf << random.below(4);
                let end = match random.below(2) {
                    0 if start + whole <= length => start + whole,
                    _ => end,
                };
                let more = random.below(5);
                let (mut copy, _) = all[at].0.copy_range(start, end, more).expect("memory");
                let mut model = all[at].1[start..end].to_vec();
                if more == 1 {
                    copy.push(make(1));
                } else {
                    copy.extend(&vec![make(1); more], &[], 0);
                }
                model.extend(vec![1; more]);
                if all.len() < 6 {
                    all.push((copy, model));
                } else {
                    all[random.below(6)] = (copy, model);
                }
            }
            7 => {
                let (other, more) = all[random.below(all.len())].clone();
                if length + more.len() < 60 * leaf {
                    let (items, model) = &mut all[at];
                    items.grow(more.len()).expect("memory");
                    items.append(&other);
                    model.extend(more);
                }
            }
            8 => {
                let (items, model) = &all[at];
                let taken: Vec<T> = Taken::of(items.clone()).collect();
                assert!(taken.iter().map(read).eq(model.iter().copied()));
                assert_eq!(Taken::of(items.clone()).len(), length);
                let again = Chunks::from_vec(taken);
                assert!(again.parts().map(read).eq(items.parts().map(read)));
            }
            _ => {}
        }
        pay(random.below(500));
        assert!(all.iter().all(|(items, _)| is_trim(items)));
        if round % 8 == 0 {
            for (items, model) in &all {
                assert_eq!(items.len(), model.len());
                assert_eq!(items.parts().len(), model.len());
                assert!(items.parts().map(read).eq(model.iter().copied()));
                for _ in 0..5 {
                    let place = random.below(model.len() + 2);
                    assert_eq!(items.get(place).map(read), model.get(place).copied());
                }
            }
        }
    }
}

/// A slice that loses its first item is found, and one that is cut in the wrong place.
#[test]
fn sequences_that_share_blocks_agree_with_vectors() {
    let texts = |seed| agrees_with_vectors::<ProdSlot>(seed, 1 << 20, numbered, number_of);
    for seed in 1..=6 {
        texts(seed * 77_777);
        agrees_with_vectors::<i64>(seed * 1_009, 1 << 20, |n| n as i64, |item| *item as usize);
    }
    agrees_with_vectors::<bool>(5, 2, |n| n == 1, |item| usize::from(*item));
    assert!(nothing_waits());
    let numbers = || {
        for seed in 1..=6 {
            agrees_with_vectors::<i64>(seed * 1_009, 1 << 20, |n| n as i64, |item| *item as usize);
        }
    };
    assert!(fails(|| with_defect(Defect::LosesFirst, || texts(77_777))));
    assert!(fails(|| with_defect(Defect::MissesStart, numbers)));
    assert!(fails(|| with_defect(Defect::HidesMuch, numbers)));
    DEFECT.set(None);
}

#[cfg(all(target_os = "linux", target_env = "gnu"))]
#[global_allocator]
static ALLOCATOR: firth_vm_glibc_memory::Counting = firth_vm_glibc_memory::Counting;

/// No operation on a sequence asks the allocator for more than it counts and the
/// `SMALL_PER_STEP` that a step may take without. There are more leaves than the root has
/// children, so that there are branches, and other sequences hold most of them. The
/// allocator itself says what it was asked for.
#[cfg(all(target_os = "linux", target_env = "gnu"))]
fn counts_what_it_asks_for<T: Cell>(seed: u64, item: T) {
    let leaf = Chunks::<T>::LEAF;
    let mut random = Random(seed);
    let _deferring = Deferring::start();
    // One that is short of the full root, one with a full root, and two with branches.
    let make = |leaves: usize| {
        let mut items = Chunks::new();
        for _ in 0..leaves {
            items.grow(leaf).expect("memory");
            items.extend(&vec![item.clone(); leaf], &[], 0);
        }
        items
    };
    let first = [4, 129, 131, 300].map(make);
    let mut kept = first.to_vec();
    let mut over = Vec::new();
    for round in 0..4_000 {
        let at = random.below(kept.len());
        let mut items = if random.below(3) == 0 {
            core::mem::replace(&mut kept[at], Chunks::new())
        } else {
            kept[at].clone()
        };
        let length = items.len();
        let before = || {
            let asked = firth_vm_glibc_memory::asked();
            (asked - OUTSIDE_BYTES.get(), COUNTED_HERE.get())
        };
        let kind = random.below(6);
        let mut told = String::new();
        let (start, end) = random.range(length, leaf);
        let more = [1, 3, leaf, 3 * leaf + 7][random.below(4)];
        let new = vec![item.clone(); more];
        let other = kept[random.below(kept.len())].clone();
        let (asked, counted) = before();
        match kind {
            0 => {
                items.grow(1).expect("memory");
                items.push(item.clone());
            }
            1 => {
                items.grow(more).expect("memory");
                items.extend(&new, &[], 0);
            }
            2 if length > 0 => {
                let place = start.min(length - 1);
                items.write_room(place).expect("memory");
                *items.get_mut(place).expect("inside").0 = item.clone();
            }
            3 => {
                items.cut_room(start, end).expect("memory");
                items.cut(start, end);
            }
            4 => {
                let more = more.min(leaf);
                let (mut copy, _) = items.copy_range(start, end, more).expect("memory");
                copy.extend(&new[..more], &[], 0);
                items = copy;
            }
            5 if length + other.len() < 700 * leaf => {
                items.grow(other.len()).expect("memory");
                items.append(&other);
            }
            _ => {}
        }
        let (asked_then, counted_then) = before();
        let (asked, counted) = (asked_then - asked, counted_then - counted);
        if asked > counted + SMALL_PER_STEP {
            told += &format!(
                "round {round}, kind {kind}: {asked} for {counted}, {start}..{end} of {length}, {more} more"
            );
            over.push(told);
        }
        assert!(is_trim(&items));
        kept[at] = if items.len() < 2 * leaf || random.below(20) == 0 {
            first[random.below(first.len())].clone()
        } else {
            items
        };
        pay(1 << 12);
    }
    assert!(
        over.is_empty(),
        "{} times: {:#?}",
        over.len(),
        &over[..over.len().min(9)]
    );
}

#[cfg(all(target_os = "linux", target_env = "gnu"))]
#[test]
fn an_operation_on_a_sequence_counts_what_it_asks_for() {
    for seed in 1..=3 {
        counts_what_it_asks_for::<i64>(seed * 1_009, 7);
        counts_what_it_asks_for::<bool>(seed * 77_777, true);
        counts_what_it_asks_for::<ProdSlot>(seed * 909, ProdSlot::Int(7));
    }
}

/// A cut inside the first leaf of a slice that starts there and shares it, and an index
/// so large that the start of the slice cannot be added to it.
#[test]
fn a_slice_that_starts_inside_a_leaf_is_cut_and_read() {
    let whole = Chunks::from_vec((0..40_000_i64).collect());
    let (part, _) = whole.copy_range(1, 39_000, 0).expect("memory");
    let mut again = part.clone();
    again.cut_room(5, 15).expect("memory");
    again.cut(5, 15);
    assert!(again.parts().copied().eq(6..16));
    let mut own = part.clone();
    assert_eq!(part.get(38_998), Some(&38_999));
    for past in [38_999, usize::MAX] {
        assert_eq!(part.get(past), None);
        assert!(own.own_mut(past).is_none() && own.get_mut(past).is_none());
    }
}

/// The packed forms are taken apart in one piece.
#[test]
fn a_packed_sequence_is_one_vector_again() {
    for (length, start, end) in [(3, 0, 3), (1_025, 1, 1_025), (300_000, 5_000, 299_999)] {
        let whole: Vec<i64> = (0..length).collect();
        let expected = &whole[start..end];
        let mut items = Chunks::from_vec(whole.clone());
        let kept = items.clone();
        items.cut_room(start, end).expect("memory");
        items.cut(start, end);
        assert_eq!(items.clone().into_vec(), expected);
        assert_eq!(items.into_vec(), expected);
        assert_eq!(kept.into_vec(), whole);
    }
}

/// Which of the first `count` texts a slice of them still holds.
fn slice_holds_only_its_items(count: usize, start: usize, end: usize, shared: bool) {
    let rows: Vec<Rc<TextBytes>> = (0..count)
        .map(|n| Rc::new(TextBytes(n.to_string().into_bytes())))
        .collect();
    let held = || rows.iter().map(|row| Rc::strong_count(row) - 1);
    let slots = rows.iter().map(|row| ProdSlot::Text(Rc::clone(row)));
    let mut items = Chunks::from_vec(slots.collect());
    if shared {
        items = items.copy_range(start, end, 0).expect("memory").0;
    } else {
        items.cut_room(start, end).expect("memory");
        items.cut(start, end);
    }
    let expected = (0..count).map(|at| usize::from((start..end).contains(&at)));
    assert!(held().eq(expected), "{start}..{end} of {count}, {shared}");
    drop(items);
    assert!(held().all(|held| held == 0));
}

/// A slice holds no value that is outside it, whether it was cut or copied, and
/// whether it shares its leaves or, being short, does not.
#[test]
fn a_slice_lets_go_of_what_is_outside() {
    for shared in [false, true] {
        for (start, end) in [
            (200, 500),
            (300, 900),
            (1, 700),
            (0, 30),
            (257, 258),
            (700, 700),
        ] {
            slice_holds_only_its_items(1_000, start, end, shared);
        }
        for (start, end) in [(300, 19_999), (1, 17_000), (256, 16_640), (0, 18_000)] {
            slice_holds_only_its_items(20_000, start, end, shared);
        }
        let hidden = || slice_holds_only_its_items(20_000, 300, 19_999, shared);
        assert!(fails(|| with_defect(Defect::KeepsHidden, hidden)));
        DEFECT.set(None);
    }
}

/// `eq`, `text.from-bytes`, `seq.concat`, `text.lt` and the final stack read a sequence
/// whose first item is not the first of its leaf, and that shares its leaves.
#[test]
fn a_slice_of_a_slice_is_read_from_its_start() {
    let bytes: Vec<i64> = (0..40_000).map(|n| n * 7 % 251).collect();
    // 1,500 to 39,000 of all, and 100 to 30,000 of that: 1,600 to 31,500.
    let part = &bytes[1_600..31_500];
    let sliced = "dup pushi:1500 pushi:39000 prim:seq.slice[Int] dup \
                  pushi:100 pushi:30000 prim:seq.slice[Int] swap drop";
    let run = |code: String, mut more: Vec<Value>| {
        more.push(seq_int(&bytes));
        let image = production_image(&[("main", code.as_str())]);
        let program = ProductionProgram::load(&image, &default_registry()).expect("loads");
        let report = program.run("main", more, ProductionLimits::default());
        assert_eq!(report.status, ProductionStatus::Complete, "{code}");
        assert!(nothing_waits());
        report.stack
    };
    let whole = seq_int(&bytes);
    assert!(run(String::from(sliced), vec![]) == [whole.clone(), seq_int(part)]);
    for (last, equal) in [(part[29_899], true), (part[29_899] + 1, false)] {
        let mut other = part.to_vec();
        other[29_899] = last;
        let stack = run(
            format!("{sliced} roll:2 prim:eq[Seq(Int)]"),
            vec![seq_int(&other)],
        );
        assert!(stack == [whole.clone(), Value::Bool(equal)]);
    }
    let as_text = Value::text(part.iter().map(|byte| *byte as u8).collect());
    assert!(run(format!("{sliced} prim:text.from-bytes"), vec![]) == [whole.clone(), as_text]);
    let joined = [part, part].concat();
    let stack = run(format!("{sliced} dup prim:seq.concat[Int]"), vec![]);
    assert!(stack == [whole, seq_int(&joined)]);
}

/// The most bytes that a step may move: an append to a sequence that something else
/// holds copies its tail, moves that to a leaf, 8 KiB each, and copies a branch of 128
/// references of 16 bytes for each of the levels below the root, of which there is one
/// at 2^20 items.
const MOVED_IN_A_STEP: usize = 2 * 8_192 + 2_048;
/// The most parts that a step may free. That append allocates 8 KiB for the tail, 8 for
/// the leaf and three branches, less than 24 KiB with their lists, and frees a part for
/// each 16 bytes, 1,536. Any allocating step frees 24, and a drop 256. The last thing
/// that each of these takes can count for 256 more: a leaf of texts, freed whole.
const FREED_IN_A_STEP: usize = 1_536 + 24 + 256 + 3 * WINDOW;

/// The most work of one step of `work`, which leaves nothing, when `make` has made its
/// operands, in steps that may take any time.
fn most_work(words: &[(&str, &str)], make: &str, work: &str, stack: &[Value]) -> (usize, usize) {
    let run = |main: String, from| {
        let words = [&[("main", main.as_str())], words].concat();
        let program = ProductionProgram::load(&node_image(&words), &default_registry());
        MOST_WORK.take();
        WORK_FROM.set(from);
        let program = program.expect("loads");
        let report = program.run("main", stack.to_vec(), ProductionLimits::default());
        assert_eq!(report.status, ProductionStatus::Complete);
        assert_eq!(report.stack.is_empty(), from > 0);
        report.cost.steps
    };
    let made = run(String::from(make), 0);
    run(format!("{make} {work}"), made);
    WORK_FROM.set(0);
    MOST_WORK.take()
}

/// A word of `programs.rs` in the notation of `node_image`.
fn braced(code: &str) -> String {
    let code = code.replace("pushq:[", "{").replace(" ] ", " } ");
    code.split_whitespace().collect::<Vec<_>>().join(" ")
}

/// `item` drops a sequence, appends to another and writes to it, does both again while
/// a copy is kept, and reads each for the last time.
fn work_on(element: &str, length: usize) -> String {
    let push = format!("dup roll:2 swap prim:seq.push[{element}] swap ");
    let set = |at: usize| format!("dup roll:2 swap pushi:{at} swap prim:seq.set[{element}] swap ");
    let read = format!("pushi:5 prim:seq.at[{element}] drop ");
    [
        "roll:2 drop ",
        &push.repeat(3),
        &(set(0) + &set(length / 2) + &set(length + 2)),
        // The copy that is kept is full to the end of its last leaf at 2^k items.
        "swap dup roll:2 ",
        &(set(length / 2) + &push + &push),
        "drop ",
        &read,
        &read,
    ]
    .concat()
}

/// No step moves or frees more than a fixed amount, whatever the length: the same bound
/// at every size and for every kind of item.
#[test]
fn a_step_does_a_fixed_amount_of_work() {
    let name = |n: usize| Value::text(n.to_string().into_bytes());
    type Items = fn(usize) -> Value;
    let kinds: [(&str, Items, Value); 5] = [
        (
            "Int",
            |n| seq_int(&(0..n as i64).collect::<Vec<_>>()),
            Value::Int(1),
        ),
        ("Bool", |n| seq_bool(&vec![true; n]), Value::Bool(false)),
        (
            "Text",
            |n| {
                let name = |n: usize| Value::text(n.to_string().into_bytes());
                seq_of(DataType::Text, (0..n).map(name).collect())
            },
            name(0),
        ),
        (
            "Seq(Int)",
            |n| {
                let rows = (0..n as i64).map(|n| seq_int(&[n])).collect();
                seq_of(DataType::Seq(Arc::new(DataType::Int)), rows)
            },
            seq_int(&[1]),
        ),
        (
            "@Chain",
            |n| seq_of(named("Chain"), (0..n as i64).map(|n| chain(&[n])).collect()),
            chain(&[1]),
        ),
    ];
    for (element, items, item) in &kinds {
        let leaf = match *element {
            "Int" => 1_024,
            "Bool" => 8_192,
            _ => 256,
        };
        for (first, doublings) in [
            (leaf - 1, 0),
            (leaf, 0),
            (leaf + 1, 0),
            (1 << 9, 5),
            (1 << 9, 8),
            (1 << 9, 11),
        ] {
            let length = first << doublings;
            let double = format!("dup prim:seq.concat[{element}] ").repeat(doublings);
            let make = format!("roll:2 {double} roll:2 {double} roll:2");
            let stack = [items(first), items(first), item.clone()];
            let (moved, freed) = most_work(&[], &make, &work_on(element, length), &stack);
            assert!(
                moved <= MOVED_IN_A_STEP,
                "{moved} bytes: {element} {length}"
            );
            assert!(
                freed <= FREED_IN_A_STEP,
                "{freed} parts: {element} {length}"
            );
            if length == 1 << 20 {
                assert!(
                    moved > 0 && freed >= UNITS_AT_DROP,
                    "{moved} {freed}: {element} {length}"
                );
            }
        }
    }
}

/// From empty to 2^k items a sequence only ever moves its last leaf; one that doubles
/// moves all.
#[test]
fn filling_a_sequence_moves_a_leaf_at_a_time() {
    let fill = braced(bench::FILL.1);
    let filled = |length: i64| {
        let code = "prim:seq.empty[Int] swap word:fill drop";
        most_work(&[("fill", &fill)], "dup drop", code, &[Value::Int(length)]).0
    };
    for power in [11, 14, 17] {
        assert_eq!(filled(1 << power), 8_192);
    }
    // The last growth, from 8,192 integers.
    let doubled = with_defect(Defect::Doubles, || filled(1 << 14));
    assert_eq!(doubled, 65_536);
    assert!(doubled > MOVED_IN_A_STEP);
}

/// Values nested deep, a long text and rows are dropped in steps of a fixed size too.
/// Freed at once, rows are not.
#[test]
fn a_drop_frees_a_fixed_number_of_parts() {
    let [spin, rows, grow] = [bench::SPIN, bench::ROWS, bench::GROW].map(|(name, code)| {
        let code = braced(code);
        (name, code)
    });
    let nest = "dup pushi:0 prim:eq[Int] { drop } \
                { pushi:1 prim:int.sub swap quote swap word:nest } if";
    let words = [
        (spin.0, spin.1.as_str()),
        (rows.0, &rows.1),
        (grow.0, &grow.1),
        ("nest", nest),
        MAKE,
        MORE,
    ];
    let work = |make: &str| most_work(&words, make, "drop pushi:3000 word:spin", &[]).1;
    for make in [
        "pushi:16384 word:make",
        "pushi:131072 word:make",
        "pushv:text:61 pushi:67108864 word:grow",
        "pushi:5 pushi:16384 word:nest",
        "pushi:5 pushi:131072 word:nest",
        "prim:seq.empty[Seq(Int)] pushi:16384 word:rows",
        "prim:seq.empty[Seq(Int)] pushi:131072 word:rows",
        // Two captures of one sequence.
        "prim:seq.empty[Seq(Int)] pushi:16384 word:rows dup quote swap quote compose",
    ] {
        let freed = work(make);
        assert!(freed <= FREED_IN_A_STEP, "{freed} parts: {make}");
        assert!(freed >= UNITS_AT_DROP, "nothing was counted: {make}");
    }
    let at_once = with_defect(Defect::FreesAtOnce, || {
        work("prim:seq.empty[Seq(Int)] pushi:16384 word:rows")
    });
    // Each row is a part at least, and a step may free no more than 2,584.
    assert!(at_once >= 16_384);
}

/// A sequence of n rows is held by all 300 items of another, 256 of them in one leaf. That
/// one is replaced in a third, by a step that frees no more than any other.
#[test]
fn a_write_that_lets_go_of_many_references_to_one_value_frees_a_fixed_number_of_parts() {
    let same = "dup pushi:0 prim:eq[Int] { drop swap drop } \
                { pushi:1 prim:int.sub swap pick:2 prim:seq.push[Seq(Seq(Int))] swap \
                word:same } if";
    let [rows, spin] = [bench::ROWS, bench::SPIN].map(|(name, code)| (name, braced(code)));
    let words = [(rows.0, rows.1.as_str()), (spin.0, &spin.1), ("same", same)];
    let work = |n: usize| {
        let make = format!(
            "prim:seq.empty[Seq(Seq(Seq(Int)))] prim:seq.empty[Seq(Int)] pushi:{n} word:rows \
             prim:seq.empty[Seq(Seq(Int))] pushi:300 word:same prim:seq.push[Seq(Seq(Seq(Int)))]"
        );
        let write = "pushi:0 prim:seq.empty[Seq(Seq(Int))] prim:seq.set[Seq(Seq(Seq(Int)))] \
                     pushi:3000 word:spin drop";
        most_work(&words, &make, write, &[]).1
    };
    for n in [1 << 14, 1 << 17] {
        let freed = work(n);
        assert!(freed <= FREED_IN_A_STEP, "{freed} units: {n} rows");
        assert!(freed >= UNITS_AT_DROP);
    }
    assert!(with_defect(Defect::FreesAtOnce, || work(1 << 14)) >= 16_384);
}

/// A row of 600 texts is read out of a sequence of 300 rows, which is dropped. Its last 44
/// rows are not in the leaf of the first one, and are let go of before it: with the 600
/// texts of the last they are more than the 256 units of a drop, so for a while what waits
/// still holds the row that was read. The first write copies what it shares: its last block, of 600 - 512
/// = 88 texts, and one leaf of 256, at 16 bytes each. The write after it, in the same
/// leaf, and the append copy nothing.
#[test]
fn a_row_that_only_garbage_holds_too_is_copied_by_the_path() {
    let row = |at: usize| {
        let name = |n: usize| Value::text(n.to_string().into_bytes());
        let length = if at == 0 || at == 299 { 600 } else { 0 };
        seq_of(DataType::Text, (0..length).map(name).collect())
    };
    let rows = seq_of(
        DataType::Seq(Arc::new(DataType::Text)),
        (0..300).map(row).collect(),
    );
    let write = "pushi:3 pushv:text:78 prim:seq.set[Text] ";
    let code =
        format!("pushi:0 prim:seq.at[Seq(Text)] {write} {write} pushv:text:78 prim:seq.push[Text]");
    let image = production_image(&[("main", code.as_str())]);
    let copied = || {
        let program = ProductionProgram::load(&image, &default_registry()).expect("loads");
        let stack = vec![rows.clone()];
        let report = program.run("main", stack, ProductionLimits::default());
        let mut expected: Vec<Value> = (0..600)
            .map(|n: usize| Value::text(n.to_string().into_bytes()))
            .collect();
        expected[3] = text(b"x");
        expected.push(text(b"x"));
        assert!(report.stack == [seq_of(DataType::Text, expected)]);
        report.copied_bytes
    };
    assert_eq!(copied(), (88 + 256) * 16);
    assert_eq!(with_defect(Defect::CopiesWhole, copied), 600 * 16);
}

/// The counts of the allocations that can fail are by hand: the list in which the
/// inputs are kept can fail to grow and then when it is counted, and what a sequence
/// needs is made sure of once for the copy and once for the write to it.
#[test]
fn a_write_without_memory_leaves_a_long_sequence() {
    // Five whole leaves: the last is the tail, and full.
    let items: Vec<i64> = (0..5 * 1_024).collect();
    let long = seq_int(&items);
    let mut written = items.clone();
    written[0] = 7;
    let written = seq_int(&written);
    let int = Value::Int;
    // Copied paths, a path of a sequence held once, and the append that needs a leaf.
    let set = "dup pushi:0 pushi:7 prim:seq.set[Int]";
    for (name, code, pc, before, count) in [
        (
            "set",
            set.to_owned(),
            3,
            vec![long.clone(), long.clone(), int(0), int(7)],
            4,
        ),
        (
            "set again",
            format!("{set} pushi:2000 pushi:8 prim:seq.set[Int]"),
            6,
            vec![long.clone(), written, int(2_000), int(8)],
            1,
        ),
        (
            "push",
            "dup pushi:7 prim:seq.push[Int]".to_owned(),
            2,
            vec![long.clone(), long.clone(), int(7)],
            4,
        ),
        (
            "push to one held once",
            "pushi:7 prim:seq.push[Int]".to_owned(),
            1,
            vec![long.clone(), int(7)],
            1,
        ),
        // It makes sure of the room for what it adds once, before it takes the operands.
        (
            "concat",
            "pushi:5 pushi:3000 prim:seq.slice[Int] prim:seq.empty[Int] pushi:7 \
             prim:seq.push[Int] roll:1 prim:seq.concat[Int]"
                .to_owned(),
            7,
            vec![seq_int(&[7]), seq_int(&items[5..3_000])],
            1,
        ),
        (
            "slice",
            "pushi:5 pushi:3000 prim:seq.slice[Int]".to_owned(),
            2,
            vec![long.clone(), int(5), int(3_000)],
            1,
        ),
    ] {
        let image = production_image(&[("main", code.as_str())]);
        let failed = keeps_operands(name, &image, core::slice::from_ref(&long), pc, &before);
        assert_eq!(failed.len(), count, "{name}");
        for report in failed {
            // Only the instructions before it are charged.
            assert_eq!((report.cost.kernel, report.fault_kernel), (pc as u64, 0));
        }
    }
}

/// A sequence holds one of 5,000 rows twice, so that one is let go of whole when it was
/// written out. During a run a drop would free 256 units of it. `run_reporting` checks
/// that none waits when the next value is written out.
#[test]
fn a_value_that_was_written_out_is_not_held_any_more() {
    let row = DataType::Seq(Arc::new(DataType::Int));
    let rows = seq_of(row.clone(), (0..5_000).map(|n| seq_int(&[n])).collect());
    let twice = "dup prim:seq.empty[Seq(Seq(Int))] roll:1 prim:seq.push[Seq(Seq(Int))] \
                 roll:1 prim:seq.push[Seq(Seq(Int))] pushi:1";
    let image = production_image(&[("main", twice)]);
    let program = ProductionProgram::load(&image, &default_registry()).expect("loads");
    let report = program.run("main", vec![rows.clone()], ProductionLimits::default());
    let both = seq_of(DataType::Seq(Arc::new(row)), vec![rows.clone(), rows]);
    assert!(report.stack == [both, Value::Int(1)]);
}

/// It panics when it is asked for the arguments, with something waiting.
struct Panics;
impl Host for Panics {
    fn read_line(&mut self, _: &mut Vec<u8>) -> Result<bool, HostError> {
        Ok(false)
    }
    fn read_all(&mut self, _: &mut Vec<u8>) -> Result<(), HostError> {
        Ok(())
    }
    fn write(&mut self, _: Stream, _: &[u8]) -> Result<(), HostError> {
        Ok(())
    }
    fn arg_count(&self) -> u64 {
        assert!(!waits(), "something waits");
        0
    }
    fn arg(&self, _: u64) -> Option<&[u8]> {
        None
    }
    fn read_file(&mut self, _: &[u8], _: &mut Vec<u8>) -> Result<bool, HostError> {
        Ok(false)
    }
    fn write_file(&mut self, _: &[u8], _: &[u8]) -> Result<bool, HostError> {
        Ok(false)
    }
    fn finish(&mut self) -> Result<(), HostError> {
        Ok(())
    }
}

/// A program that lets go of 5,000 rows, 10,000 units of work, and then goes on without
/// making anything still has them freed: 256 units at each of 60 pauses or more. The host
/// panics if any waits when it is asked for the arguments.
#[test]
fn a_program_that_makes_nothing_more_has_what_waits_freed() {
    let ends = |turns: usize| {
        let main = format!(
            "prim:seq.empty[Seq(Int)] pushi:5000 word:rows drop pushi:{turns} word:count \
             prim:io.arg-count drop"
        );
        let count = "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
                     pushq:[ pushi:1 prim:int.sub word:count ] if";
        let words = [("main", main.as_str()), ("count", count), bench::ROWS];
        let program = ProductionProgram::load(&production_image(&words), &default_registry());
        let program = program.expect("loads");
        let report = program.run_world("main", ProductionLimits::default(), &mut Panics);
        assert_eq!(report.status, ProductionStatus::Complete);
    };
    // Six steps or more each.
    ends(10 << 10);
    assert!(fails(|| ends(1)));
    assert!(nothing_waits());
}

/// Outside a run nothing waits: not after a value that no run dropped, nor after a run,
/// whether it ended well, at a fault, at a limit, or by a panic of its host.
#[test]
fn nothing_waits_outside_a_run() {
    let rows = |count: i64| {
        let rows = (0..count).map(|n| seq_int(&[n])).collect();
        seq_of(DataType::Seq(Arc::new(DataType::Int)), rows)
    };
    drop(share_data(rows(5_000)));
    assert!(nothing_waits());
    let main = |code| production_image(&[("main", code)]);
    for (code, steps) in [("drop", 10), ("drop drop", 10), ("drop pushi:1 drop", 2)] {
        let program = ProductionProgram::load(&main(code), &default_registry()).expect("loads");
        let limits = ProductionLimits {
            max_steps: Some(steps),
            ..ProductionLimits::default()
        };
        program.run("main", vec![rows(5_000)], limits);
        assert!(nothing_waits(), "{code}");
    }

    let words = [
        (
            "main",
            "prim:seq.empty[Seq(Int)] pushi:2000 word:rows drop prim:io.arg-count drop",
        ),
        bench::ROWS,
    ];
    let program = ProductionProgram::load(&production_image(&words), &default_registry());
    let program = program.expect("loads");
    assert!(fails(|| {
        program.run_world("main", ProductionLimits::default(), &mut Panics);
    }));
    assert!(nothing_waits());
}

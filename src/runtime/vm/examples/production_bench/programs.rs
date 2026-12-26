// Hand-written kernel programs for the production executor's benchmarks and
// agreement tests. They are written in the shape the compiler emits (`PICK`
// to read a value that is used again, `ROLL` and `SWAP` to move one that is
// not), as dictionary rows for `decode_fixture_line`, with whitespace-separated
// tokens and `[ ... ]` for a quotation. Each benchmark's expected result is
// computed independently (`expected_*`), not by either executor.
//
// This file is shared by `examples/production_bench/main.rs`, `examples/step_times`,
// `src/tests_production.rs` and `src/tests_chunks.rs`, so it uses nothing but `alloc`/`std` strings.

/// `sum-to` exactly as `firthCompile` lowers `examples/programs/sum-to.firth`:
/// a tail-recursive scalar loop, `n -- 1 + 2 + ... + n`.
pub const SUM_TO: &[(&str, &str)] = &[
    ("main", "pushi:0 swap word:sum_hacc"),
    (
        "sum_hacc",
        "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
         pushq:[ dup pushi:1 prim:int.sub pushq:[ prim:int.add ] dip word:sum_hacc ] if",
    ),
];

/// `fill`: `xs n -- xs'`, appending n-1, n-2, ..., 0. The sequence is held
/// once (moved by `SWAP`, never copied), so each append is constant time.
pub const FILL: (&str, &str) = (
    "fill",
    "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
     pushq:[ pushi:1 prim:int.sub swap pick:1 prim:seq.push[Int] swap word:fill ] if",
);

/// Insertion sort of `n-1, ..., 0` (reversed input, the worst case): `n -- xs`.
/// Reading an element needs a copy of the sequence (`PICK`), because
/// `seq.at[Int]` consumes the sequence it reads.
pub const SORT: &[(&str, &str)] = &[
    (
        "main",
        "prim:seq.empty[Int] swap word:fill pushi:1 word:sort_hfrom",
    ),
    FILL,
    (
        "sort_hfrom",
        "dup pick:2 prim:seq.len[Int] prim:cmp.lt \
         pushq:[ dup roll:2 swap word:sink swap pushi:1 prim:int.add word:sort_hfrom ] \
         pushq:[ drop ] if",
    ),
    (
        "sink",
        "pushi:0 pick:1 prim:cmp.lt \
         pushq:[ pick:1 pick:1 pushi:1 prim:int.sub prim:seq.at[Int] \
                 pick:2 pick:2 prim:seq.at[Int] \
                 pick:1 pick:1 prim:cmp.gt \
                 pushq:[ roll:3 pick:3 pushi:1 prim:int.sub roll:2 prim:seq.set[Int] \
                         pick:2 roll:2 prim:seq.set[Int] swap pushi:1 prim:int.sub word:sink ] \
                 pushq:[ drop drop drop ] if ] \
         pushq:[ drop ] if",
    ),
];

/// The sieve of Eratosthenes on a `Seq Bool`, then a count of the primes
/// below n: `n -- count`.
pub const SIEVE: &[(&str, &str)] = &[
    (
        "main",
        "prim:seq.empty[Bool] swap word:trues \
         pushi:0 pushb:false prim:seq.set[Bool] pushi:1 pushb:false prim:seq.set[Bool] \
         pushi:2 word:sieve_hfrom pushi:0 pushi:0 word:count",
    ),
    (
        "trues",
        "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
         pushq:[ pushi:1 prim:int.sub swap pushb:true prim:seq.push[Bool] swap word:trues ] if",
    ),
    (
        "cross",
        "pick:1 pick:3 prim:seq.len[Bool] prim:cmp.lt \
         pushq:[ roll:2 pick:2 pushb:false prim:seq.set[Bool] roll:2 roll:2 \
                 dup roll:2 prim:int.add swap word:cross ] \
         pushq:[ drop drop ] if",
    ),
    (
        "sieve_hfrom",
        "dup dup prim:int.mul pick:2 prim:seq.len[Bool] prim:cmp.lt \
         pushq:[ pick:1 pick:1 prim:seq.at[Bool] \
                 pushq:[ swap pick:1 dup prim:int.mul pick:2 word:cross swap ] pushq:[ ] if \
                 pushi:1 prim:int.add word:sieve_hfrom ] \
         pushq:[ drop ] if",
    ),
    (
        "count",
        "dup pick:3 prim:seq.len[Bool] prim:cmp.lt \
         pushq:[ pick:2 pick:1 prim:seq.at[Bool] \
                 pushq:[ swap pushi:1 prim:int.add swap ] pushq:[ ] if \
                 pushi:1 prim:int.add word:count ] \
         pushq:[ drop swap drop ] if",
    ),
];

/// `examples/programs/sort.firth` exactly as `firthCompile` lowers it, with
/// `sort` as `main`: `xs -- xs'`. Each `if` captures the sequence in both of
/// its branches.
pub const COMPILED_SORT: &[(&str, &str)] = &[
    ("main", "pushi:1 word:sort_hfrom"),
    (
        "sort_hfrom",
        "dup pick:2 prim:seq.len[Int] prim:cmp.lt pick:2 quote roll:2 quote compose \
         pushq:[ swap pick:1 word:sink swap pushi:1 prim:int.add word:sort_hfrom ] compose \
         roll:2 quote pushq:[ ] compose if",
    ),
    (
        "sink",
        "pushi:0 pick:1 prim:cmp.lt pick:2 quote roll:2 quote compose \
         pushq:[ pick:1 pick:1 pick:3 pick:3 pushi:1 prim:int.sub prim:seq.at[Int] \
                 roll:4 roll:4 prim:seq.at[Int] word:sink_hpair ] compose \
         roll:2 quote pushq:[ ] compose if",
    ),
    (
        "sink_hpair",
        "dup pick:2 prim:cmp.lt \
         pick:4 quote roll:4 quote compose roll:2 quote compose roll:2 quote compose \
         pushq:[ roll:3 pick:3 pushi:1 prim:int.sub roll:3 prim:seq.set[Int] \
                 pick:2 roll:2 prim:seq.set[Int] swap pushi:1 prim:int.sub word:sink ] compose \
         roll:2 quote pushq:[ ] compose if",
    ),
];

/// `examples/programs/sieve.firth` exactly as `firthCompile` lowers it, with
/// `prime-count` as `main`: `n -- count`.
pub const COMPILED_SIEVE: &[(&str, &str)] = &[
    ("main", "word:sieve pushi:0 pushi:0 word:count_hfrom"),
    (
        "sieve",
        "pushq:[ prim:seq.empty[Bool] ] dip pushi:0 swap word:trues_hfrom \
         pushi:0 word:clear_hif_hinside pushi:1 word:clear_hif_hinside \
         pushi:2 word:sieve_hfrom",
    ),
    (
        "trues_hfrom",
        "pick:1 pick:1 prim:cmp.lt pick:3 quote roll:3 quote compose roll:2 quote compose \
         pushq:[ roll:2 pushb:true prim:seq.push[Bool] roll:2 pushi:1 prim:int.add roll:2 \
                 word:trues_hfrom ] compose \
         roll:2 quote pushq:[ ] compose if",
    ),
    (
        "clear_hif_hinside",
        "dup pick:2 prim:seq.len[Bool] prim:cmp.lt pick:2 quote roll:2 quote compose \
         pushq:[ swap swap pushb:false prim:seq.set[Bool] ] compose \
         roll:2 quote pushq:[ ] compose if",
    ),
    (
        "cross_hfrom",
        "pick:1 pick:3 prim:seq.len[Bool] prim:cmp.lt \
         pick:3 quote roll:3 quote compose roll:2 quote compose \
         pushq:[ roll:2 pick:2 pushb:false prim:seq.set[Bool] roll:2 pick:2 prim:int.add roll:2 \
                 word:cross_hfrom ] compose \
         roll:2 quote pushq:[ ] compose if",
    ),
    (
        "sieve_hfrom",
        "dup pick:1 prim:int.mul pick:2 prim:seq.len[Bool] prim:cmp.lt \
         pick:2 quote roll:2 quote compose \
         pushq:[ pick:1 pick:1 prim:seq.at[Bool] pick:2 quote pick:2 quote compose \
                 pushq:[ swap pick:1 pick:2 prim:int.mul roll:2 word:cross_hfrom ] compose \
                 roll:3 quote pushq:[ ] compose if \
                 swap pushi:1 prim:int.add word:sieve_hfrom ] compose \
         roll:2 quote pushq:[ ] compose if",
    ),
    (
        "count_hfrom",
        "dup pick:3 prim:seq.len[Bool] prim:cmp.lt \
         roll:3 quote roll:2 quote compose pick:2 quote compose \
         pushq:[ pick:2 roll:3 pick:3 prim:seq.at[Bool] \
                 pick:2 quote pushq:[ pushi:1 prim:int.add ] compose \
                 roll:3 quote pushq:[ ] compose if \
                 roll:2 pushi:1 prim:int.add word:count_hfrom ] compose \
         roll:2 quote pushq:[ ] compose if",
    ),
];

/// The sum of a sequence of n elements (`n-1, ..., 0`): `n -- sum`.
pub const SEQ_SUM: &[(&str, &str)] = &[
    (
        "main",
        "prim:seq.empty[Int] swap word:fill pushi:0 pushi:0 word:sum_hseq",
    ),
    FILL,
    (
        "sum_hseq",
        "dup pick:3 prim:seq.len[Int] prim:cmp.lt \
         pushq:[ pick:2 pick:1 prim:seq.at[Int] roll:2 prim:int.add swap \
                 pushi:1 prim:int.add word:sum_hseq ] \
         pushq:[ drop swap drop ] if",
    ),
];

/// Per-operation timing on a sequence held once: `n k -- xs` builds n
/// elements, then runs k iterations of the operation in `body`.
pub fn sequence_operation(body: &str) -> Vec<(&'static str, String)> {
    vec![
        (
            "main",
            String::from("prim:seq.empty[Int] roll:2 word:fill swap word:repeat"),
        ),
        (FILL.0, String::from(FILL.1)),
        (
            "repeat",
            format!(
                "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
                 pushq:[ pushi:1 prim:int.sub {body} word:repeat ] if"
            ),
        ),
    ]
}

/// `xs k -- xs' k`: replaces element 0 with k.
pub const SET_BODY: &str = "swap pushi:0 pick:2 prim:seq.set[Int] swap";
/// `xs k -- xs' k`: appends k.
pub const PUSH_BODY: &str = "swap pick:1 prim:seq.push[Int] swap";
/// `xs k -- xs k`: reads element 0 of a sequence it keeps.
pub const READ_BODY: &str = "pick:1 pushi:0 prim:seq.at[Int] drop";
/// `xs k -- xs k`: replaces element 0 of a copy, so that the bytes of a
/// sequence it keeps have to be copied.
pub const SET_COPY_BODY: &str = "pick:1 pushi:0 pick:2 prim:seq.set[Int] drop";

// Programs over long sequences. Each takes n and leaves one integer.

/// `rows n -- rows'`: appends n rows of one integer.
pub const ROWS: (&str, &str) = (
    "rows",
    "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
     pushq:[ pushi:1 prim:int.sub swap prim:seq.empty[Int] pick:2 prim:seq.push[Int] \
             prim:seq.push[Seq(Int)] swap word:rows ] if",
);

/// `xs n -- xs'`: sets each of the first n items to its index, from the last on.
pub const SETS: (&str, &str) = (
    "sets",
    "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
     pushq:[ pushi:1 prim:int.sub swap pick:1 dup prim:seq.set[Int] swap word:sets ] if",
);

/// `n --`: n turns that each make a small quotation and drop it.
pub const SPIN: (&str, &str) = (
    "spin",
    "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
     pushq:[ pushi:1 prim:int.sub dup quote drop word:spin ] if",
);

/// `t n -- t'`: doubles a text while n is at least 2, halving n.
pub const GROW: (&str, &str) = (
    "grow",
    "dup pushi:2 prim:cmp.lt pushq:[ drop ] \
     pushq:[ pushi:2 prim:int.div swap dup prim:text.concat swap word:grow ] if",
);

/// `s t n -- s' t`: appends the integers of `t` to `s`, n times.
pub const LEAVES: (&str, &str) = (
    "leaves",
    "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
     pushq:[ pushi:1 prim:int.sub roll:2 pick:2 prim:seq.concat[Int] roll:2 roll:2 \
             word:leaves ] if",
);

/// `texts t n -- texts' t`: appends n texts, each a new one of `t` and an `a`.
pub const TEXTS: (&str, &str) = (
    "texts",
    "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
     pushq:[ pushi:1 prim:int.sub roll:2 pick:2 pushv:text:61 prim:text.concat \
             prim:seq.push[Text] roll:2 roll:2 word:texts ] if",
);

/// Writes to each of n integers: 5, the item at 5.
pub const REPLACE: &[(&str, &str)] = &[
    (
        "main",
        "dup prim:seq.empty[Int] swap word:fill swap word:sets pushi:5 prim:seq.at[Int]",
    ),
    FILL,
    SETS,
];

/// Lets go of n rows of one integer, four times: 4.
pub const ROWS_DROPPED: &[(&str, &str)] = &[
    (
        "main",
        "dup word:one dup word:one dup word:one word:one pushi:4",
    ),
    ("one", "prim:seq.empty[Seq(Int)] swap word:rows drop"),
    ROWS,
];

/// Joins 60,000 integers to a copy of them n times, and lets go of the result: 60,000.
pub const CHURN_INTS: &[(&str, &str)] = &[
    (
        "main",
        "prim:seq.empty[Int] pushi:60000 word:fill swap word:churn prim:seq.len[Int]",
    ),
    FILL,
    (
        "churn",
        "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
         pushq:[ pushi:1 prim:int.sub swap dup dup prim:seq.concat[Int] drop swap word:churn ] if",
    ),
];

/// The same with 30,000 texts: 30,000.
pub const CHURN_TEXTS: &[(&str, &str)] = &[
    (
        "main",
        "prim:seq.empty[Text] pushv:text:61 pushi:30000 word:texts drop swap word:churn \
         prim:seq.len[Text]",
    ),
    TEXTS,
    (
        "churn",
        "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
         pushq:[ pushi:1 prim:int.sub swap dup dup prim:seq.concat[Text] drop swap word:churn ] if",
    ),
];

/// The same with one text of 450,000 bytes: 450,000.
pub const CHURN_TEXT: &[(&str, &str)] = &[
    (
        "main",
        "pushv:text:61 pushi:524288 word:grow pushi:0 pushi:450000 prim:text.slice \
         swap word:churn prim:text.len",
    ),
    GROW,
    (
        "churn",
        "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
         pushq:[ pushi:1 prim:int.sub swap dup dup prim:text.concat drop swap word:churn ] if",
    ),
];

/// Non-tail recursion n deep: `n -- n`, one frame per level.
pub const DEEP: &[(&str, &str)] = &[(
    "main",
    "dup pushi:0 prim:eq[Int] pushq:[ ] \
     pushq:[ pushi:1 prim:int.sub word:main pushi:1 prim:int.add ] if",
)];

/// Recursion with no base case and no tail call.
pub const RUNAWAY: &[(&str, &str)] = &[("main", "pushi:1 word:main prim:int.add")];

pub fn expected_sum_to(n: i64) -> i64 {
    n * (n + 1) / 2
}

pub fn expected_sorted(n: i64) -> Vec<i64> {
    (0..n).collect()
}

pub fn expected_prime_count(n: i64) -> i64 {
    (2..n)
        .filter(|candidate| {
            (2..*candidate)
                .take_while(|d| d * d <= *candidate)
                .all(|d| candidate % d != 0)
        })
        .count() as i64
}

pub fn expected_seq_sum(n: i64) -> i64 {
    n * (n - 1) / 2
}

/// Turns whitespace-separated tokens into the comma-separated form of a
/// fixture row.
pub fn fixture_tokens_of(code: &str) -> String {
    let mut out = String::new();
    for token in code.split_whitespace() {
        if token != "]" && !out.is_empty() && !out.ends_with('[') {
            out.push(',');
        }
        out.push_str(token);
    }
    out
}

/// A `decode_fixture_line` row running `main` of `words` on `stack`.
pub fn fixture_row<S: AsRef<str>>(words: &[(&str, S)], stack: &[i64]) -> String {
    let main = words
        .iter()
        .find(|(name, _)| *name == "main")
        .map(|(_, code)| fixture_tokens_of(code.as_ref()))
        .unwrap_or_default();
    let dictionary: Vec<String> = words
        .iter()
        .filter(|(name, _)| *name != "main")
        .map(|(name, code)| format!("{name}={}", fixture_tokens_of(code.as_ref())))
        .collect();
    let stack: Vec<String> = stack.iter().map(|value| value.to_string()).collect();
    format!(
        "bench|{}|{}|{main}|terminal|-|0|-|0",
        if stack.is_empty() {
            String::from("-")
        } else {
            stack.join(",")
        },
        if dictionary.is_empty() {
            String::from("-")
        } else {
            dictionary.join(";")
        },
    )
}

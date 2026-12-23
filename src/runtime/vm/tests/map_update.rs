//! `map.update-by` changes the value of a key with no copy of what the value
//! holds: the map lets go of a value before the caller's quotation runs, so a
//! push on a sequence in it is made in place.
//!
//! The words are the library's, not written again here: `map_update.request.json`
//! is what `firth run src/runtime/vm/tests/map_update.firth --stack '[5,3]'`
//! gives its VM. To make it again, run that with `--vm` naming a script that
//! saves its standard input. This crate cannot compile Firth, so the first test
//! compares the source of `update-by` with the one that was compiled.
#![cfg(feature = "std")]

use firth_vm::{
    Image, ProductionLimits, ProductionStatus, Value, decode_vm_run_request, default_registry,
    execute_production,
};

const LIBRARY: &str = include_str!("../../../../stdlib/map.firth");

/// The word that the request was compiled from.
const UPDATE_BY: &str = "  : update-by
    (forall ρ K V; ρ m:Map K V key:K absent:V change:[ v:V -- v:V ]
      before:[ a:K b:K -- r:Bool ] -- ρ m:Map K V)
    locals { absent change before }
    { locals { m key }
    { m Map match {
        empty [ Map.empty key absent change call Map.empty join ]
        node { n }
          [ n Node.unpack drop locals { left here value right }
            { key here before call
              [ left key absent change before update-by here value right balance ]
              [ here key before call
                [ left here value right key absent change before update-by balance ]
                [ left here value change call right join ] if ] if } ] } } };
";

/// The keys of the map, 1 to 5. One is at the top and the others lie at each
/// side of it, so these take every branch of `update-by`.
const KEYS: std::ops::RangeInclusive<i64> = 1..=5;

fn image() -> Image {
    decode_vm_run_request(include_str!("map_update.request.json"))
        .expect("a well-formed request")
        .image
}

/// The bytes that `entry` copies when it adds `count` integers to the sequence
/// of `key`, with the length of the sequence checked.
fn copied(image: &Image, entry: &str, key: i64, count: i64) -> u64 {
    let report = execute_production(
        image,
        entry,
        vec![Value::Int(key), Value::Int(count)],
        &default_registry(),
        ProductionLimits::default(),
    );
    assert_eq!(report.status, ProductionStatus::Complete);
    assert_eq!(report.stack, vec![Value::Int(count)]);
    report.copied_bytes
}

#[test]
fn the_compiled_word_is_the_one_in_the_library() {
    assert!(
        LIBRARY.contains(UPDATE_BY),
        "map.update-by has changed: compile map_update.firth again and copy the word here"
    );
}

#[test]
fn an_update_copies_nothing_at_any_length() {
    let image = image();
    for key in KEYS {
        for count in [10, 100, 1_000] {
            assert_eq!(copied(&image, "updates", key, count), 0, "{key}, {count}");
        }
    }
}

/// The known-bad input: after `map.get-by` the map still holds the sequence, so
/// each push copies what is there, 8 bytes for each integer.
#[test]
fn a_get_and_a_put_copy_the_whole_sequence_each_time() {
    let image = image();
    for key in KEYS {
        for count in [10, 100, 1_000] {
            let bytes = copied(&image, "puts", key, count);
            let sequences = 8 * (count * (count - 1) / 2) as u64;
            assert!(bytes >= sequences, "{bytes} bytes at {key}, {count}");
        }
    }
}

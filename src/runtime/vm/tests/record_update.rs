//! `R.update-f` changes a field with no copy of what the field holds
//! (`dec.data-and-match-syntax`), when nothing else holds it: the record is gone
//! when the quotation runs, so a write is made in place. The words are those the compiler makes of
//!
//! ```text
//! record Bag { name:Text items:Seq Int }
//! record Box { bag:Bag }
//! : add (forall ρ; ρ b:Bag n:Int -- ρ b:Bag)
//!   locals { b n } { b [ n prim seq.push ] Bag.update-items };
//! : add-by-set (forall ρ; ρ b:Bag n:Int -- ρ b:Bag)
//!   locals { b n } { b b Bag.items n prim seq.push Bag.set-items };
//! ```
//!
//! and of `add` one record deeper.
#![cfg(feature = "std")]

use firth_vm::{
    CaseDecl, DataType, Declarations, Image, ProductionLimits, ProductionStatus, TypeDecl, Value,
    decode, decode_fixture_line, default_registry, encode_image, execute_production,
    seal_image_with_types,
};

#[allow(dead_code)]
#[path = "../examples/production_bench/programs.rs"]
mod programs;

/// `r q -- r'` on a `Bag`, for the field `items`.
const UPDATE_ITEMS: &str = "swap dup prim:node.get[Bag,0,0] quote swap prim:node.get[Bag,0,1] \
     swap pushq:[ swap call ] dip dip prim:node.make[Bag,0]";

const ADD_BY_SET: &str = "pick:1 roll:2 prim:node.get[Bag,0,1] roll:2 prim:seq.push[Int] \
     prim:node.put[Bag,0,1]";

fn record(name: &str, fields: &[(&str, DataType)]) -> TypeDecl {
    TypeDecl {
        name: name.into(),
        cases: vec![CaseDecl {
            name: "pack".into(),
            fields: fields
                .iter()
                .map(|(name, held)| ((*name).into(), held.clone()))
                .collect(),
        }],
    }
}

fn image(words: &[(&str, &str)]) -> Image {
    let untyped = decode_fixture_line(&programs::fixture_row(words, &[]))
        .expect("well-formed words")
        .image;
    let items = DataType::Seq(DataType::Int.into());
    let types = Declarations::new(vec![
        record("Bag", &[("name", DataType::Text), ("items", items)]),
        record("Box", &[("bag", DataType::Named("Bag".into()))]),
    ])
    .expect("well-formed types");
    let sealed = seal_image_with_types(1, types, untyped.words);
    decode(&encode_image(&sealed)).expect("well-formed image")
}

/// The bytes that `pushes` runs of `add` copy, on a record made by `start`
/// and read by `finish`, with the length of the sequence checked.
fn copied(add: &str, start: &str, finish: &str, pushes: i64) -> u64 {
    let start = format!(
        "pushv:text:78 prim:seq.empty[Int] prim:node.make[Bag,0] {start} swap word:fill {finish}"
    );
    let fill = "dup pushi:0 prim:eq[Int] pushq:[ drop ] \
         pushq:[ swap pick:1 word:add swap pushi:1 prim:int.sub word:fill ] if";
    let image = image(&[("main", &start), ("fill", fill), ("add", add)]);
    let report = execute_production(
        &image,
        "main",
        vec![Value::Int(pushes)],
        &default_registry(),
        ProductionLimits::default(),
    );
    assert_eq!(report.status, ProductionStatus::Complete);
    assert_eq!(report.stack, vec![Value::Int(pushes)]);
    report.copied_bytes
}

#[test]
fn an_update_copies_nothing_at_any_length() {
    let add = format!("quote pushq:[ prim:seq.push[Int] ] compose {UPDATE_ITEMS}");
    let length = "prim:node.get[Bag,0,1] prim:seq.len[Int]";
    let deep = format!(
        "quote pushq:[ prim:seq.push[Int] ] compose quote pushq:[ {UPDATE_ITEMS} ] compose \
         swap prim:node.get[Box,0,0] swap call prim:node.make[Box,0]"
    );
    let deep_length = format!("prim:node.get[Box,0,0] {length}");
    for pushes in [10, 100, 1_000] {
        assert_eq!(copied(&add, "", length, pushes), 0, "{pushes}");
        let inside = copied(&deep, "prim:node.make[Box,0]", &deep_length, pushes);
        assert_eq!(inside, 0, "one record deeper, {pushes}");
        // The planted defect: the record holds the sequence while it grows, so
        // each push copies what is there, 8 bytes for each integer.
        let by_set = copied(ADD_BY_SET, "", length, pushes);
        let sequences = 8 * (pushes * (pushes - 1) / 2) as u64;
        assert!(by_set >= sequences, "{by_set} bytes at {pushes}");
    }
}

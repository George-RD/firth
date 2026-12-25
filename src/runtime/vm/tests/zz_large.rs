#![allow(dead_code)]
mod endless;
use endless::Scratch;
#[test]
fn dump() {
    let Ok(to) = std::env::var("DUMP") else { return };
    let scratch = Scratch::new("dump-large");
    let main = format!(
        "pushi:0 prim:io.arg drop prim:io.write-out pushv:text:{} {} pushi:16 word:round",
        "61".repeat(8),
        "dup prim:text.concat ".repeat(17)
    );
    let doubled = "dup prim:text.concat ".repeat(5);
    let round = format!(
        "pick:1 pushv:text:61 prim:text.concat {doubled} pushv:text:61 prim:text.concat pick:2 {doubled} \
         pick:3 prim:seq.empty[Text] pick:4 word:fill \
         roll:3 roll:3 prim:text.concat drop drop drop pushi:1 prim:int.add word:round"
    );
    let image = scratch.image(&[
        ("main", &main),
        ("round", &round),
        (
            "fill",
            "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ pushi:1 prim:int.sub swap pick:2 \
             pushv:text:61 prim:text.concat prim:seq.push[Text] swap word:fill ] if",
        ),
    ]);
    std::fs::copy(image, std::path::Path::new(&to).join("large")).unwrap();
}

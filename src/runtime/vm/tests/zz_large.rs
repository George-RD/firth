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
    // Each round fills and drops 40 parts and then keeps 20, in memory that is reused.
    let start = |doublings, end: &str| format!(
        "pushi:0 prim:io.arg drop prim:io.write-out pushv:text:{} {} {end}",
        "61".repeat(8), "dup prim:text.concat ".repeat(doublings));
    let fill = "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ pushi:1 prim:int.sub swap pick:2 \
                pushv:text:61 prim:text.concat prim:seq.push[Text] swap word:fill ] if";
    // One of four kept, the others dropped at once.
    let sparse = "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ pushi:1 prim:int.sub swap \
                pick:2 pushv:text:61 prim:text.concat pick:3 pushv:text:62 prim:text.concat \
                pick:4 pushv:text:63 prim:text.concat drop drop prim:seq.push[Text] swap word:sparse ] if";
    for (name, doublings, times) in [
        ("cycle-48", 2, 15000), ("cycle-1k", 7, 1024), ("cycle-16k", 11, 64),
        ("cycle-128k", 14, 8), ("cycle-1m", 17, 1), ] {
        let image = scratch.image(&[
            ("main", &start(doublings, "prim:seq.empty[Text] word:round")),
            ("round", &format!("pick:1 prim:seq.empty[Text] pushi:{} word:fill drop drop pushi:{} word:fill word:round", 40 * times, 20 * times)),
            ("fill", fill),
        ]);
        std::fs::copy(image, std::path::Path::new(&to).join(name)).unwrap();
        let image = scratch.image(&[
            ("main", &start(doublings, "prim:seq.empty[Text] word:round")),
            ("round", &format!("pick:1 prim:seq.empty[Text] pushi:{} word:fill drop drop pushi:{} word:sparse word:round", 40 * times, 7 * times)),
            ("fill", fill), ("sparse", sparse),
        ]);
        std::fs::copy(image, std::path::Path::new(&to).join(name.replace("cycle", "sparse"))).unwrap();
    }
    for (name, words) in endless::programs() {
        std::fs::copy(scratch.image(&words), std::path::Path::new(&to).join(name.replace(' ', "-"))).unwrap();
    }
}

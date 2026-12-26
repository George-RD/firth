//! Programs that need more memory than any machine has, each in its own way, and
//! the images of programs written as text.

use firth_vm::{Declarations, WordEntry};

#[allow(dead_code)]
#[path = "../../examples/production_bench/programs.rs"]
pub mod programs;

const PLAIN: &str = "(forallρ;ρ,v0:World^linear--ρ,v0:World^linear)";

pub struct Scratch(pub std::path::PathBuf);

impl Scratch {
    pub fn new(name: &str) -> Self {
        let directory =
            std::env::temp_dir().join(format!("firth-vm-memory-{}-{name}", std::process::id()));
        std::fs::create_dir_all(&directory).expect("scratch directory");
        Self(directory)
    }

    pub fn image(&self, words: &[(&str, &str)]) -> String {
        self.image_with(Declarations::default(), decoded(words))
    }

    pub fn image_with(&self, types: Declarations, mut words: Vec<WordEntry>) -> String {
        for word in &mut words {
            PLAIN.clone_into(&mut word.erased_word_type);
            word.body_digest = firth_vm::body_digest(&word.code);
        }
        let path = self.0.join("image");
        let image = firth_vm::seal_image_with_types(1, types, words);
        std::fs::write(&path, firth_vm::encode_image(&image)).expect("write");
        path.to_str().expect("a UTF-8 path").to_owned()
    }
}

pub fn decoded(words: &[(&str, &str)]) -> Vec<WordEntry> {
    firth_vm::decode_fixture_line(&programs::fixture_row(words, &[]))
        .expect("a well-formed program")
        .image
        .words
}

impl Drop for Scratch {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

/// Writes the first argument, and then goes on for ever in `more`.
pub fn programs() -> Vec<(&'static str, Vec<(&'static str, &'static str)>)> {
    let start = "pushi:0 prim:io.arg drop prim:io.write-out word:more";
    vec![
        // Frames alone.
        (
            "frames",
            vec![("main", start), ("more", "word:more pushi:1 drop")],
        ),
        // Values alone.
        (
            "values",
            vec![("main", start), ("more", "pushi:1 word:more")],
        ),
        // A new text of 6 bytes at each step.
        (
            "texts",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop dup roll:2 swap prim:io.write-out swap word:more",
                ),
                ("more", "dup dup prim:text.concat swap word:more"),
            ],
        ),
        // A new text and a frame at each level.
        (
            "texts and frames",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop dup roll:2 swap prim:io.write-out swap word:more",
                ),
                (
                    "more",
                    "dup dup prim:text.concat swap word:more pushi:1 drop",
                ),
            ],
        ),
        // One text, doubled.
        (
            "one text",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop dup roll:2 swap prim:io.write-out swap word:more",
                ),
                ("more", "dup prim:text.concat word:more"),
            ],
        ),
        // New quotations: side by side, each in the next, and joined.
        (
            "quotations",
            vec![("main", start), ("more", "pushi:1 quote word:more")],
        ),
        (
            "nested",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out pushi:1 word:more",
                ),
                ("more", "quote word:more"),
            ],
        ),
        (
            "joined",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out pushi:1 quote word:more",
                ),
                ("more", "dup compose word:more"),
            ],
        ),
        // One quotation held once, which grows by one part at a time.
        (
            "extended",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out pushi:1 quote word:more",
                ),
                ("more", "pushi:1 quote compose word:more"),
            ],
        ),
        // Two lists of texts, twice each text, that are compared after every 100,000
        // more: what `eq` keeps grows with them and no other part does so then.
        (
            "eq",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out prim:seq.empty[Text] \
                     prim:seq.empty[Text] word:more",
                ),
                (
                    "more",
                    "pushi:100000 word:fill pick:1 pick:1 prim:eq[Seq(Text)] drop word:more",
                ),
                (
                    "fill",
                    "dup pushi:0 prim:eq[Int] pushq:[ drop ] pushq:[ pushi:1 prim:int.sub roll:2 word:twice \
                     roll:2 word:twice roll:2 word:fill ] if",
                ),
                (
                    "twice",
                    "pushv:text:61 pushv:text:62 prim:text.concat dup roll:2 swap \
                     prim:seq.push[Text] swap prim:seq.push[Text]",
                ),
            ],
        ),
        // Files whose name is a text that doubles. None has such a name.
        (
            "name read",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out pushi:1 prim:io.arg drop word:more",
                ),
                (
                    "more",
                    "dup prim:text.concat swap pick:1 prim:io.read-file drop drop swap word:more",
                ),
            ],
        ),
        (
            "name written",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out pushi:1 prim:io.arg drop word:more",
                ),
                (
                    "more",
                    "dup prim:text.concat swap pick:1 pushv:text:61 prim:io.write-file drop swap \
                     word:more",
                ),
            ],
        ),
        // Texts of about 24,000 bytes, whose failure is reported, and between them
        // sixteen quotations, whose failure is not. Between two checks by steps
        // there is room for more than 16 MiB of the texts.
        (
            "both",
            vec![
                ("main", start),
                (
                    "more",
                    "pushi:1 prim:io.arg drop swap pushi:1 quote quote quote quote quote quote \
                     quote quote quote quote quote quote quote quote quote quote swap word:more",
                ),
            ],
        ),
        // The whole of an endless input, and its lines.
        (
            "read-all",
            vec![
                (
                    "main",
                    "pushi:0 prim:io.arg drop prim:io.write-out prim:io.read-all drop",
                ),
                ("more", "drop"),
            ],
        ),
        (
            "lines",
            vec![
                ("main", start),
                ("more", "prim:io.read-line drop swap word:more"),
            ],
        ),
    ]
}

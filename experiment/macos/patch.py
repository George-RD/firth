"""Puts the counting allocator into a copy of the VM: patch.py <copy>."""
import pathlib
import shutil
import sys

vm = pathlib.Path(sys.argv[1])
shutil.copytree(pathlib.Path(__file__).parent / "counted", vm / "counted")


def change(name, old, new):
    path = vm / name
    text = path.read_text()
    assert text.count(old) == 1, (name, old, text.count(old))
    path.write_text(text.replace(old, new))


change("Cargo.toml", 'std = ["dep:rustix"]\n',
       'std = ["dep:rustix"]\ngood = ["counted/good"]\nraw = ["counted/raw"]\n'
       'atomic = ["counted/atomic"]\nmost = ["counted/most"]\n\n[dependencies]\n'
       'counted = { path = "counted" }\n')
change("src/main.rs", "fn main() -> ExitCode {",
       "#[global_allocator]\nstatic ALLOCATOR: counted::Counted = counted::Counted::new();\n\n"
       "fn main() -> ExitCode {")
change("src/memory_limit.rs", '''/// Limits this process, or says''', '''pub fn limit() -> Option<Limit> {
    if let Some(bytes) = std::env::var("PROTO_LIMIT").ok().and_then(|text| text.parse().ok()) {
        crate::ALLOCATOR.set_limit(bytes as usize);
        return Some(Limit { bytes, source: Source::Free });
    }
    system_limit()
}

/// Limits this process, or says''')
path = vm / "src/memory_limit.rs"
text = path.read_text()
for system in ('#[cfg(target_os = "linux")]', '#[cfg(not(target_os = "linux"))]'):
    old = system + "\npub fn limit()"
    assert text.count(old) == 1
    text = text.replace(old, system + "\npub fn system_limit()")
path.write_text(text)
change("src/exec.rs", "    let (status, mut message) = outcome(",
       '''    if std::env::var_os("PROTO_LIMIT").is_some() {
        eprintln!("proto most {}", crate::ALLOCATOR.most());
        eprintln!("proto held {}", crate::ALLOCATOR.held());
    }
    let (status, mut message) = outcome(''')
path = vm / "tests/run_memory.rs"
text = path.read_text().replace('#![cfg(target_os = "linux")]', "#![allow(dead_code)]")
path.write_text(text + '''
#[test]
fn proto_images() {
    let to = std::path::PathBuf::from(std::env::var("PROTO_IMAGES").expect("a directory"));
    let mut all = programs();
    all.push((
        "deep",
        vec![
            ("main", "pushi:1100000 word:more drop"),
            (
                "more",
                "dup pushi:0 prim:eq[Int] pushq:[ ] \\
                 pushq:[ pushi:1 prim:int.sub word:more pushi:1 prim:int.add ] if",
            ),
        ],
    ));
    for (name, words) in all {
        let scratch = Scratch::new("proto");
        let image = scratch.image(&words);
        std::fs::copy(&image, to.join(name.replace(' ', "-") + ".image")).expect("copied");
    }
}
''')

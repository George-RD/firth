"""Puts the check of real memory into a copy of the VM: patch.py <copy>."""
import pathlib
import shutil
import sys

vm = pathlib.Path(sys.argv[1])
shutil.copytree(pathlib.Path(__file__).parent / "footprint", vm / "footprint")


def change(name, old, new):
    path = vm / name
    text = path.read_text()
    assert text.count(old) == 1, (name, old, text.count(old))
    path.write_text(text.replace(old, new))


change("Cargo.toml", 'std = ["dep:rustix"]\n', 'std = ["dep:rustix", "dep:footprint"]\n')
change("Cargo.toml", "\n[lib]\n", """
[target.'cfg(target_os = "macos")'.dependencies]
footprint = { path = "footprint", optional = true }

[lib]
""")
change("src/memory.rs", "        let mut asked = Vec::<u8>::new();", """        if past_limit(MEMORY_LEFT) {
            return Err(VmError::AllocationFailure);
        }
        let mut asked = Vec::<u8>::new();""")
change("src/memory.rs", """    if values.capacity() - values.len() >= additional {
        return Ok(());""", """    if values.capacity() - values.len() >= additional {
        let written = additional.saturating_mul(size_of::<T>());
        if written > SMALL_PER_STEP {
            return memory_counted(written);
        }
        return Ok(());""")
change("src/memory.rs", """    values
        .try_reserve(additional)
        .map_err(|_| VmError::AllocationFailure)?;
    memory_counted""", """    #[cfg(feature = "std")]
    {
        let wanted = values
            .len()
            .saturating_add(additional)
            .max(values.capacity().saturating_mul(2))
            .saturating_mul(size_of::<T>());
        if wanted >= 1 << 20 && past_limit(wanted.saturating_add(MEMORY_LEFT)) {
            return Err(VmError::AllocationFailure);
        }
    }
    values
        .try_reserve(additional)
        .map_err(|_| VmError::AllocationFailure)?;
    memory_counted""")
path = vm / "src/memory.rs"
path.write_text(path.read_text() + """
#[cfg(feature = "std")]
static LIMIT: core::sync::atomic::AtomicUsize = core::sync::atomic::AtomicUsize::new(usize::MAX);
#[cfg(feature = "std")]
static READS: core::sync::atomic::AtomicUsize = core::sync::atomic::AtomicUsize::new(0);

/// The real memory of this process may not pass `bytes` from now on.
#[cfg(feature = "std")]
pub fn limit_held(bytes: usize) {
    LIMIT.store(bytes, core::sync::atomic::Ordering::Relaxed);
}

/// How often the real memory was read.
#[cfg(feature = "std")]
pub fn held_reads() -> usize {
    READS.load(core::sync::atomic::Ordering::Relaxed)
}

/// The real memory of this process, or all there is where it cannot be read.
#[cfg(all(feature = "std", target_os = "macos"))]
pub fn held() -> usize {
    footprint::held().map_or(usize::MAX, |bytes| bytes as usize)
}

/// The real memory of this process, or all there is where it cannot be read.
#[cfg(all(feature = "std", not(target_os = "macos")))]
pub fn held() -> usize {
    std::fs::read_to_string("/proc/self/statm")
        .ok()
        .and_then(|text| text.split(' ').nth(1)?.parse::<usize>().ok())
        .map_or(usize::MAX, |pages| pages * 4096)
}

#[cfg(feature = "std")]
fn past_limit(more: usize) -> bool {
    let limit = LIMIT.load(core::sync::atomic::Ordering::Relaxed);
    if limit == usize::MAX {
        return false;
    }
    READS.fetch_add(1, core::sync::atomic::Ordering::Relaxed);
    held().saturating_add(more) > limit
}
""")
change("src/memory_limit.rs", "/// Limits this process, or says", """/// The limit of the experiment: `PROTO_LIMIT`, or on macOS 7/8 of what is free.
pub fn limit() -> Option<Limit> {
    let given = std::env::var("PROTO_LIMIT").ok().and_then(|text| text.parse().ok());
    #[cfg(target_os = "macos")]
    let given = given.or_else(|| footprint::free().map(|free| free - free / 8));
    let Some(bytes) = given else {
        return system_limit();
    };
    firth_vm::limit_held(bytes as usize);
    Some(Limit { bytes, source: Source::Free })
}

/// Limits this process, or says""")
path = vm / "src/memory_limit.rs"
text = path.read_text()
for system in ('#[cfg(target_os = "linux")]', '#[cfg(not(target_os = "linux"))]'):
    old = system + "\npub fn limit()"
    assert text.count(old) == 1
    text = text.replace(old, system + "\npub fn system_limit()")
path.write_text(text)
change("src/exec.rs", "    let (status, mut message) = outcome(", '''    if std::env::var_os("PROTO_LIMIT").is_some() {
        eprintln!("proto held {}", firth_vm::held());
        eprintln!("proto reads {}", firth_vm::held_reads());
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

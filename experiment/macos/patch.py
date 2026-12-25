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
    #[cfg(all(feature = "std", target_os = "macos"))]
    let before = (values.capacity() * size_of::<T>(), tracing().then(held));
    values
        .try_reserve(additional)
        .map_err(|_| VmError::AllocationFailure)?;
    #[cfg(all(feature = "std", target_os = "macos"))]
    if let (bytes @ 0x10_0000.., Some(held_before)) = before {
        std::eprintln!(
            "trace grow {} to {} KiB: held {} before, {} after, most {}",
            bytes >> 10,
            (values.capacity() * size_of::<T>()) >> 10,
            held_before >> 10,
            held() >> 10,
            footprint::most().unwrap_or(0) >> 10
        );
    }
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
    let now = held();
    let more = more.saturating_add(margin());
    #[cfg(target_os = "macos")]
    if tracing() {
        let before = LAST.swap(now, core::sync::atomic::Ordering::Relaxed);
        if now > before.saturating_add(MEMORY_LEFT) {
            std::eprintln!("trace rose: held {} KiB at the check before, {} now, wants {}", before >> 10, now >> 10, more >> 10);
        }
    }
    #[cfg(target_os = "macos")]
    if tracing() {
        let most = footprint::most().unwrap_or(0) as usize;
        if most > MOST.swap(most, core::sync::atomic::Ordering::Relaxed) && most > limit {
            std::eprintln!("trace passed the limit: held {} KiB, wants {}, most {}", now >> 10, more >> 10, most >> 10);
        }
    }
    #[cfg(target_os = "macos")]
    if now.saturating_add(more) > limit && std::env::var_os("PROTO_RELIEF").is_some() {
        let given = footprint::give_back();
        RELIEFS.fetch_add(1, core::sync::atomic::Ordering::Relaxed);
        let then = held();
        if tracing() {
            std::eprintln!("trace relief: {} KiB given back, held {} before, {} after", given >> 10, now >> 10, then >> 10);
        }
        return then.saturating_add(more) > limit;
    }
    now.saturating_add(more) > limit
}

#[cfg(all(feature = "std", target_os = "macos"))]
static LAST: core::sync::atomic::AtomicUsize = core::sync::atomic::AtomicUsize::new(0);
/// What more than `MEMORY_LEFT` a check leaves: `PROTO_MARGIN` MiB.
#[cfg(feature = "std")]
fn margin() -> usize {
    static MARGIN: std::sync::OnceLock<usize> = std::sync::OnceLock::new();
    *MARGIN.get_or_init(|| std::env::var("PROTO_MARGIN").ok().and_then(|text| text.parse().ok()).unwrap_or(0) << 20)
}
#[cfg(all(feature = "std", target_os = "macos"))]
static MOST: core::sync::atomic::AtomicUsize = core::sync::atomic::AtomicUsize::new(0);
/// How often freed memory was given back.
#[cfg(all(feature = "std", target_os = "macos"))]
pub static RELIEFS: core::sync::atomic::AtomicUsize = core::sync::atomic::AtomicUsize::new(0);

#[cfg(all(feature = "std", target_os = "macos"))]
fn tracing() -> bool {
    static ON: std::sync::OnceLock<bool> = std::sync::OnceLock::new();
    *ON.get_or_init(|| std::env::var_os("PROTO_TRACE").is_some())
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
        #[cfg(target_os = "macos")]
        eprintln!("proto reliefs {:?}, most at the end {:?}", firth_vm::RELIEFS, footprint::most());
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

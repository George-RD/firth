//! The settings of the allocator of glibc while a program runs (`keep_freed_memory`):
//! they are there for all of a run, with another inside it too, and are put back when it
//! ends, by a panic of its host too. One test in a process of its own, since the settings
//! are those of the process.
#![cfg(all(target_os = "linux", target_env = "gnu"))]

use std::panic::{AssertUnwindSafe, catch_unwind};

use firth_vm::{
    Host, HostError, Image, ProductionLimits, ProductionStatus, Stream, default_registry,
    execute_production_world,
};

#[allow(dead_code)]
mod endless;

/// Whether the allocator maps a block of so many MiB by itself, as it does at first. Such a
/// block starts 16 bytes into a page. While it keeps what is freed it takes a block of less
/// than 32 MiB from the heap, where this one starts elsewhere. After a run the block has to
/// be larger than any that the heap still has room for.
fn maps(mib: usize) -> bool {
    let block = core::hint::black_box(Vec::<u8>::with_capacity(mib << 20));
    block.as_ptr() as usize % 4096 == 16
}

/// Runs another program, if it has one, when it is asked for the input, and may then panic.
struct Nests<'a> {
    inner: Option<&'a Image>,
    panics: bool,
    kept: Vec<bool>,
}

impl Host for Nests<'_> {
    fn read_line(&mut self, _: &mut Vec<u8>) -> Result<bool, HostError> {
        Ok(false)
    }
    fn read_all(&mut self, _: &mut Vec<u8>) -> Result<(), HostError> {
        self.kept.push(!maps(18));
        if let Some(inner) = self.inner {
            let ran = run(inner, &mut firth_vm::ScriptedHost::default());
            assert_eq!(ran, ProductionStatus::Complete);
        }
        self.kept.push(!maps(18));
        assert!(!self.panics, "a planted panic");
        Ok(())
    }
    fn write(&mut self, _: Stream, _: &[u8]) -> Result<(), HostError> {
        Ok(())
    }
    fn arg_count(&self) -> u64 {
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

fn run(image: &Image, host: &mut dyn Host) -> ProductionStatus {
    let limits = ProductionLimits::default();
    execute_production_world(image, "main", &default_registry(), limits, host).status
}

#[test]
fn the_settings_of_the_allocator_last_as_long_as_the_outermost_run() {
    let image = |main| {
        let words = endless::decoded(&[("main", main)]);
        firth_vm::seal_image_with_types(1, firth_vm::Declarations::default(), words)
    };
    let (outer, inner) = (image("prim:io.read-all drop"), image("pushi:1 drop"));
    // Without this glibc raises its own threshold when the first large block is freed.
    firth_vm::keep_freed_memory();
    run(&inner, &mut firth_vm::ScriptedHost::default());
    assert!(maps(30), "kept after a run");
    for (inner, panics) in [(Some(&inner), false), (None, true), (Some(&inner), true)] {
        let mut host = Nests {
            inner,
            panics,
            kept: Vec::new(),
        };
        let ended = catch_unwind(AssertUnwindSafe(|| run(&outer, &mut host)));
        assert_eq!(ended.is_err(), panics);
        assert_eq!(host.kept, [true, true], "before and after a run inside");
        assert!(maps(30), "kept after a run, panics: {panics}");
    }
}

//! The two things macOS says about memory that Rust's standard library lacks.
//! Both only read.
#![no_std]
#![cfg(target_os = "macos")]

/// The real memory of this process in bytes, its "footprint": what it has
/// written to and not given back, compressed or swapped out memory included.
#[must_use]
pub fn held() -> Option<u64> {
    // SAFETY: `rusage_info_v0` is integers only, for which zero is a value.
    let mut usage: libc::rusage_info_v0 = unsafe { core::mem::zeroed() };
    // SAFETY: for `RUSAGE_INFO_V0` the kernel writes one `rusage_info_v0`, and
    // `usage` is one, borrowed for the call alone.
    let status = unsafe {
        libc::proc_pid_rusage(
            libc::getpid(),
            libc::RUSAGE_INFO_V0,
            (&raw mut usage).cast(),
        )
    };
    (status == 0).then_some(usage.ri_phys_footprint)
}

/// The memory in bytes that nobody uses, or that the kernel can take back without
/// compressing it or writing it out: free pages, those of files and purgeable
/// ones. The kernel may answer with numbers up to about a second old.
// `libc` marks `mach_host_self` deprecated in favour of another crate, which
// would be one more to trust for the same call.
#[allow(deprecated)]
#[must_use]
pub fn free() -> Option<u64> {
    // SAFETY: `vm_statistics64` is integers only, for which zero is a value.
    let mut pages: libc::vm_statistics64 = unsafe { core::mem::zeroed() };
    let mut count = libc::HOST_VM_INFO64_COUNT;
    // SAFETY: the kernel writes at most `count` integers, which is the size of
    // `pages`, and then how many it wrote to `count`; both are borrowed for the
    // call alone.
    let status = unsafe {
        libc::host_statistics64(
            libc::mach_host_self(),
            libc::HOST_VM_INFO64,
            (&raw mut pages).cast(),
            &raw mut count,
        )
    };
    if status != libc::KERN_SUCCESS {
        return None;
    }
    // The speculative pages hold files, and are counted with those.
    let free = u64::from(pages.free_count).saturating_sub(pages.speculative_count.into())
        + u64::from(pages.external_page_count)
        + u64::from(pages.purgeable_count);
    // SAFETY: `sysconf` takes any number and touches no memory of ours.
    let page = unsafe { libc::sysconf(libc::_SC_PAGESIZE) };
    free.checked_mul(u64::try_from(page).ok()?)
}

#[cfg(test)]
mod tests {
    extern crate std;

    #[test]
    fn what_is_held_follows_what_is_written() {
        const SIZE: usize = 256 << 20;
        let before = super::held().expect("the footprint");
        let written = std::hint::black_box(std::vec![1u8; SIZE]);
        let with = super::held().expect("the footprint");
        drop(written);
        let taken = with - before;
        assert!(
            taken >= SIZE as u64 && taken < (SIZE + (64 << 20)) as u64,
            "{taken}"
        );
    }

    #[test]
    fn free_memory_is_less_than_the_machine_has() {
        let free = super::free().expect("the free memory");
        let said = std::process::Command::new("/usr/sbin/sysctl")
            .args(["-n", "hw.memsize"])
            .output()
            .expect("sysctl starts");
        let machine = std::string::String::from_utf8(said.stdout).expect("text");
        let machine: u64 = machine.trim().parse().expect("a number");
        assert!(free > 64 << 20 && free < machine, "{free} of {machine}");
    }
}

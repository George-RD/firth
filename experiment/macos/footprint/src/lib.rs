//! The two things macOS says about memory that the standard library lacks.
#![no_std]
#![cfg(target_os = "macos")]

/// The real memory of this process, in bytes.
pub fn held() -> Option<u64> {
    // SAFETY: zero is a valid value of this struct of integers.
    let mut usage: libc::rusage_info_v0 = unsafe { core::mem::zeroed() };
    // SAFETY: the kernel writes a `rusage_info_v0` there for that flavour.
    let status = unsafe {
        libc::proc_pid_rusage(
            libc::getpid(),
            libc::RUSAGE_INFO_V0,
            (&raw mut usage).cast(),
        )
    };
    (status == 0).then_some(usage.ri_phys_footprint)
}

/// The most real memory this process has held, in bytes.
pub fn most() -> Option<u64> {
    // SAFETY: as in `held`, with the struct of that flavour.
    let mut usage: libc::rusage_info_v4 = unsafe { core::mem::zeroed() };
    // SAFETY: as in `held`.
    let status = unsafe {
        libc::proc_pid_rusage(
            libc::getpid(),
            libc::RUSAGE_INFO_V4,
            (&raw mut usage).cast(),
        )
    };
    (status == 0).then_some(usage.ri_lifetime_max_phys_footprint)
}

/// Has the allocator give freed memory back to the system.
pub fn give_back() -> usize {
    // SAFETY: a null zone means every zone, and 0 all that can be had.
    unsafe { libc_give_back(core::ptr::null_mut(), 0) }
}

unsafe extern "C" {
    #[link_name = "malloc_zone_pressure_relief"]
    fn libc_give_back(zone: *mut core::ffi::c_void, goal: usize) -> usize;
}

/// The memory other programs do not use: free, and what the kernel can give back
/// without the compressor, in bytes.
#[allow(deprecated)] // `libc` points at another crate for `mach_host_self`.
pub fn free() -> Option<u64> {
    // SAFETY: zero is a valid value of this struct of integers.
    let mut vm: libc::vm_statistics64 = unsafe { core::mem::zeroed() };
    let mut count = libc::HOST_VM_INFO64_COUNT;
    // SAFETY: the kernel writes at most `count` integers.
    let status = unsafe {
        libc::host_statistics64(
            libc::mach_host_self(),
            libc::HOST_VM_INFO64,
            (&raw mut vm).cast(),
            &mut count,
        )
    };
    if status != libc::KERN_SUCCESS {
        return None;
    }
    let pages = u64::from(vm.free_count).saturating_sub(vm.speculative_count.into())
        + u64::from(vm.external_page_count)
        + u64::from(vm.purgeable_count);
    // SAFETY: it only asks for a number.
    let page = u64::try_from(unsafe { libc::sysconf(libc::_SC_PAGESIZE) }).ok()?;
    pages.checked_mul(page)
}

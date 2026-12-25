//! The memory a program may take: what is free when it starts, less a part for
//! others, or a lower limit that the user has set, or what `--memory` gives.
//!
//! On Linux the system enforces it, on address space. On macOS, whose limit of
//! address space cannot be set low enough, and with `--memory` on both, the VM
//! measures the real memory it holds (`memory.rs`).

/// Where the limit of a run comes from.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Source {
    /// `--memory`.
    Given,
    /// The memory that was free.
    Free,
    /// The limit of address space the process had already (`ulimit -v`).
    Space,
    /// The limit of data the process had already (`ulimit -d`).
    Data,
}

/// The limit of a run, in bytes.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Limit {
    pub bytes: u64,
    pub source: Source,
}

/// What a program that needed more memory than it could have is told, with the
/// `limit` where it is known. `memoryLimitText` in
/// `src/agent/Firth/Cli/Pipeline.lean` says the same for a word on a stack.
pub fn explained(limit: Option<Limit>) -> String {
    let mut text =
        String::from("a recursion that never ends is a usual cause, or a value that only grows");
    if let Some(Limit { bytes, source }) = limit {
        text.push_str(&format!("; it may have {} MiB, ", bytes >> 20));
        let set = match source {
            Source::Free => {
                text.push_str(
                    "7/8 of the memory that was free when it started; with more free it gets \
                     more, and `--memory <MiB>` sets another limit",
                );
                return text;
            }
            Source::Given => "--memory",
            Source::Space => "ulimit -v",
            Source::Data => "ulimit -d",
        };
        text.push_str(&format!(
            "the limit that was set with `{set}`; a higher one, or none, gives it more"
        ));
    }
    text
}

/// The least that `--memory` takes, in MiB: 16 are kept for what cannot fail, and
/// the VM and its image need the rest.
pub const LEAST_GIVEN_MIB: u64 = 32;

/// The bytes of a `--memory` of `mebibytes`, or what is wrong with it.
pub fn given_bytes(mebibytes: u64) -> Result<u64, String> {
    if mebibytes < LEAST_GIVEN_MIB {
        return Err(format!(
            "--memory {mebibytes} is too little: the least is {LEAST_GIVEN_MIB}, in MiB"
        ));
    }
    Ok(mebibytes.saturating_mul(1 << 20))
}

/// What a caller of `limit_given` says of its `None`.
pub const NOT_MEASURED: &str =
    "--memory needs a system that says how much memory a process holds, and this one does not";

/// The part of the `free` memory that a program may take.
#[cfg_attr(not(any(target_os = "linux", target_os = "macos")), allow(dead_code))]
fn share(free: u64) -> Limit {
    Limit {
        bytes: free - free / 8,
        source: Source::Free,
    }
}

/// The lowest of a program's `own` limit and the limits of address `space` and of
/// `data` that are set already.
fn lowest(own: Option<Limit>, space: Option<u64>, data: Option<u64>) -> Option<Limit> {
    [(space, Source::Space), (data, Source::Data)]
        .into_iter()
        .filter_map(|(bytes, source)| bytes.map(|bytes| Limit { bytes, source }))
        .chain(own)
        .min_by_key(|limit| limit.bytes)
}

/// Limits the real memory of this process to `bytes`, whatever is free. A limit
/// that the system enforces already stays. Says which is the lower, or `None`
/// where the system does not tell what a process holds.
pub fn limit_given(bytes: u64) -> Option<Limit> {
    firth_vm::held_memory()?;
    firth_vm::limit_held_memory(bytes);
    #[cfg(target_os = "linux")]
    let [space, data] = {
        use rustix::process::{Resource, getrlimit};
        [Resource::As, Resource::Data].map(|limit| getrlimit(limit).current)
    };
    #[cfg(not(target_os = "linux"))]
    let [space, data] = [None, None];
    let own = Limit {
        bytes,
        source: Source::Given,
    };
    lowest(Some(own), space, data)
}

/// The memory that is free, in bytes. `None` where the system does not say, or does
/// not say what a process holds, so that no limit could be kept.
pub fn free() -> Option<u64> {
    firth_vm::held_memory()?;
    #[cfg(target_os = "linux")]
    return linux::free(std::path::Path::new("/"));
    #[cfg(target_os = "macos")]
    return firth_vm_macos_memory::free();
    #[cfg(not(any(target_os = "linux", target_os = "macos")))]
    None
}

/// Limits this process, or says that this system does not tell how much
/// memory is free, or takes no limit.
#[cfg(target_os = "linux")]
pub fn limit() -> Option<Limit> {
    use rustix::process::{Resource, Rlimit, getrlimit, setrlimit};
    let had = getrlimit(Resource::As);
    let limit = lowest(
        linux::free(std::path::Path::new("/")).map(share),
        had.current,
        getrlimit(Resource::Data).current,
    )?;
    if limit.source == Source::Free {
        let new = Rlimit {
            current: Some(limit.bytes),
            maximum: had.maximum,
        };
        setrlimit(Resource::As, new).ok()?;
    }
    Some(limit)
}

#[cfg(target_os = "macos")]
pub fn limit() -> Option<Limit> {
    let limit = share(free()?);
    firth_vm::limit_held_memory(limit.bytes);
    Some(limit)
}

#[cfg(not(any(target_os = "linux", target_os = "macos")))]
pub fn limit() -> Option<Limit> {
    None
}

/// `firth` works out the same number for `firth run` on a stack
/// (`wordMemory` in `src/agent/Firth/Cli/Pipeline.lean`).
#[cfg(target_os = "linux")]
mod linux {
    use std::path::Path;

    /// `MemAvailable` of `/proc/meminfo`, in bytes.
    fn meminfo(text: &str) -> Option<u64> {
        let line = text
            .lines()
            .find_map(|line| line.strip_prefix("MemAvailable:"))?;
        let kibibytes: u64 = line.trim().strip_suffix("kB")?.trim().parse().ok()?;
        kibibytes.checked_mul(1024)
    }

    /// A version of control groups: where it is mounted, the files of a group
    /// that hold its limit and its use, and the lines of its `memory.stat` that
    /// count what the kernel takes back when it needs memory. In version 1 a
    /// group's use holds that of the groups in it, and so do the `total_` lines.
    struct Version {
        root: &'static str,
        max: &'static str,
        used: &'static str,
        cached: &'static [&'static str],
    }

    const VERSIONS: [Version; 2] = [
        Version {
            root: "sys/fs/cgroup/memory",
            max: "memory.limit_in_bytes",
            used: "memory.usage_in_bytes",
            cached: &["total_inactive_file", "total_active_file"],
        },
        Version {
            root: "sys/fs/cgroup",
            max: "memory.max",
            used: "memory.current",
            cached: &["inactive_file", "active_file", "slab_reclaimable"],
        },
    ];

    /// The path of this process's group in each of `VERSIONS`, from its
    /// `/proc/self/cgroup`.
    fn paths(groups: &str) -> [&str; 2] {
        let find = |wanted: fn(&str, &str) -> bool| {
            groups
                .lines()
                .find_map(|line| {
                    let (id, line) = line.split_once(':')?;
                    let (controllers, path) = line.split_once(':')?;
                    wanted(id, controllers).then_some(path.trim_start_matches('/'))
                })
                .unwrap_or("")
        };
        [
            find(|_, controllers| controllers.split(',').any(|name| name == "memory")),
            find(|id, controllers| id == "0" && controllers.is_empty()),
        ]
    }

    /// What a group leaves, from the texts of its three files. `None` for a
    /// group without a limit; one whose limit or use cannot be read is left out too.
    fn group(max: &str, used: &str, stat: &str, cached: &[&str]) -> Option<u64> {
        let max: u64 = max.trim().parse().ok()?;
        let used: u64 = used.trim().parse().ok()?;
        let cached: u64 = stat
            .lines()
            .filter_map(|line| line.split_once(' '))
            .filter(|(name, _)| cached.contains(name))
            .filter_map(|(_, bytes)| bytes.trim().parse::<u64>().ok())
            .sum();
        Some(max.saturating_sub(used.saturating_sub(cached)))
    }

    /// The least of what the machine and each control group around this process
    /// have left. In a container the path of a group may not exist under the
    /// mount; the container's own group is then at the mount itself. `system` is
    /// the root of the file system, or of a test's own.
    pub fn free(system: &Path) -> Option<u64> {
        let read = |path: &Path| std::fs::read_to_string(path).ok();
        let machine = read(&system.join("proc/meminfo")).and_then(|text| meminfo(&text));
        let groups = read(&system.join("proc/self/cgroup")).unwrap_or_default();
        let left = VERSIONS
            .iter()
            .zip(paths(&groups))
            .filter_map(|(version, own)| {
                let root = &system.join(version.root);
                root.join(own)
                    .ancestors()
                    .take_while(|path| path.starts_with(root))
                    .filter_map(|path| {
                        let max = read(&path.join(version.max))?;
                        let used =
                            read(&path.join(version.used)).unwrap_or_else(|| String::from("0"));
                        let stat = read(&path.join("memory.stat")).unwrap_or_default();
                        group(&max, &used, &stat, version.cached)
                    })
                    .min()
            });
        machine.into_iter().chain(left).min()
    }

    #[cfg(test)]
    mod tests {
        use super::{VERSIONS, free, group, meminfo, paths};

        #[test]
        fn free_memory_is_read_as_the_kernel_writes_it() {
            let text =
                "MemTotal:       16473220 kB\nMemFree:         1 kB\nMemAvailable:   15390720 kB\n";
            assert_eq!(meminfo(text), Some(15_760_097_280));
            assert_eq!(meminfo("MemTotal: 5 kB\n"), None);
        }

        #[test]
        fn what_the_kernel_caches_in_a_group_counts_as_free() {
            let [first, second] = &VERSIONS;
            // Shared memory and what programs hold are not given back.
            let stat = "anon 600\nfile 160\nshmem 30\ninactive_file 100\nactive_file 50\n\
                        slab_reclaimable 7\nslab 9\n";
            assert_eq!(group("1000\n", "700\n", stat, second.cached), Some(457));
            // Nearly full of files that were read more than once.
            let stat = "active_file 1610612736\ninactive_file 0\n";
            assert_eq!(
                group("2147483648", "2126512128", stat, second.cached),
                Some(1_631_584_256)
            );
            // The `total_` lines of version 1 count the groups inside, as its use does.
            let stat = "inactive_file 1\nactive_file 2\ntotal_inactive_file 100\n\
                        total_active_file 200\ntotal_shmem 30\n";
            assert_eq!(group("1000\n", "700\n", stat, first.cached), Some(600));
            assert_eq!(group("1000\n", "1200\n", "", second.cached), Some(0));
            assert_eq!(group("max\n", "700\n", "", second.cached), None);
        }

        /// `firthCliTest` reads the same two trees.
        #[test]
        fn free_memory_is_the_least_that_the_machine_and_its_groups_leave() {
            let fixtures = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("fixtures/memory");
            // The outer of two groups of version 2 leaves the least: 500,000,000
            // less 400,000,000 in use, of which 61,000,000 can be given back.
            assert_eq!(free(&fixtures.join("nested")), Some(161_000_000));
            // In version 1, and the path of the group is not under the mount:
            // 300,000,000 less 200,000,000, of which 50,000,000 are cached.
            assert_eq!(free(&fixtures.join("container")), Some(150_000_000));
            assert_eq!(free(&fixtures.join("none")), None);
        }

        #[test]
        fn the_groups_of_a_process_are_found_in_both_versions() {
            assert_eq!(paths("0::/user.slice/a:b\n"), ["", "user.slice/a:b"]);
            assert_eq!(
                paths("5:cpu,cpuacct:/x\n4:memory:/box/run\n1:name=systemd:/y\n0::/\n"),
                ["box/run", ""]
            );
            assert_eq!(paths("3:hugetlb,memory:/z\n"), ["z", ""]);
            assert_eq!(paths(""), ["", ""]);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{Limit, Source, explained, lowest, share};

    /// The footprint does not show memory that was never written to, so only the count of
    /// what is allocated can. Other tests may give a little back meanwhile.
    #[cfg(target_os = "macos")]
    #[test]
    fn memory_that_is_allocated_and_not_written_is_held() {
        const MIB: u64 = 1 << 20;
        let before = firth_vm::held_memory().expect("what is held");
        let room = std::hint::black_box(std::vec::Vec::<u8>::with_capacity(256 << 20));
        let with = firth_vm::held_memory().expect("what is held");
        drop(room);
        assert!(
            with >= before + 240 * MIB,
            "{before} and then {with}, with 256 MiB more allocated"
        );
    }

    #[test]
    fn the_message_of_the_default_limit_names_the_way_to_change_it() {
        assert_eq!(
            explained(Some(share(8 << 30))),
            "a recursion that never ends is a usual cause, or a value that only grows; it may \
             have 7168 MiB, 7/8 of the memory that was free when it started; with more free it \
             gets more, and `--memory <MiB>` sets another limit"
        );
    }

    #[test]
    fn a_lower_limit_that_is_set_is_kept() {
        let limit = |bytes, source| Some(Limit { bytes, source });
        assert_eq!(
            lowest(Some(share(800)), None, None),
            limit(700, Source::Free)
        );
        assert_eq!(
            lowest(Some(share(800)), Some(701), Some(702)),
            limit(700, Source::Free)
        );
        assert_eq!(
            lowest(Some(share(800)), Some(699), None),
            limit(699, Source::Space)
        );
        assert_eq!(
            lowest(Some(share(800)), Some(699), Some(698)),
            limit(698, Source::Data)
        );
        assert_eq!(lowest(None, Some(5), Some(6)), limit(5, Source::Space));
        assert_eq!(lowest(None, None, None), None);
        let given = limit(900, Source::Given);
        assert_eq!(lowest(given, None, Some(901)), given);
        assert_eq!(lowest(given, Some(899), None), limit(899, Source::Space));
    }
}

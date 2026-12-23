//! The memory a program may take: what is free when it starts, less a part for
//! others, or a lower limit that the user has set.

/// Where the limit of a run comes from.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Source {
    /// The memory that was free.
    Free,
    /// The address-space limit the process had already (`ulimit -v`).
    Set,
}

/// The limit of a run, in bytes.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub struct Limit {
    pub bytes: u64,
    pub source: Source,
}

impl Limit {
    /// What a program that needed more is told.
    pub fn explained(self) -> String {
        let mebibytes = self.bytes >> 20;
        match self.source {
            Source::Free => format!(
                "it may have {mebibytes} MiB, 7/8 of the memory that was free when it started; \
                 with more free it gets more, and `ulimit -v <KiB>` in the shell sets a lower limit"
            ),
            Source::Set => format!(
                "it may have {mebibytes} MiB, the limit that was set with `ulimit -v`; a higher \
                 one, or none, gives it more"
            ),
        }
    }
}

/// The lower of the part of the `free` memory that a program may take and the
/// limit already `set`.
#[cfg_attr(not(target_os = "linux"), allow(dead_code))]
fn lower(free: Option<u64>, set: Option<u64>) -> Option<Limit> {
    let free = free.map(|free| Limit {
        bytes: free - free / 8,
        source: Source::Free,
    });
    let set = set.map(|bytes| Limit {
        bytes,
        source: Source::Set,
    });
    match (free, set) {
        (Some(free), Some(set)) if free.bytes < set.bytes => Some(free),
        (free, set) => set.or(free),
    }
}

/// Limits this process, or says that this system does not tell how much
/// memory is free, or takes no limit.
#[cfg(target_os = "linux")]
pub fn limit() -> Option<Limit> {
    use rustix::process::{Resource, Rlimit, getrlimit, setrlimit};
    let had = getrlimit(Resource::As);
    let limit = lower(linux::free(), had.current)?;
    if limit.source == Source::Free {
        let new = Rlimit {
            current: Some(limit.bytes),
            maximum: had.maximum,
        };
        setrlimit(Resource::As, new).ok()?;
    }
    Some(limit)
}

#[cfg(not(target_os = "linux"))]
pub fn limit() -> Option<Limit> {
    None
}

/// `firth` works out the same number for `firth run` on a stack
/// (`availableMemory` in `src/agent/Firth/Cli/Pipeline.lean`).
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

    /// What a control group leaves, from its `memory.max`, `memory.current` and
    /// `memory.stat`. The kernel takes back the files it caches, so they count
    /// as free. `None` for a group without a limit.
    fn group(max: &str, current: &str, stat: &str) -> Option<u64> {
        let max: u64 = max.trim().parse().ok()?;
        let current: u64 = current.trim().parse().ok()?;
        let cached = stat
            .lines()
            .find_map(|line| line.strip_prefix("inactive_file "))
            .and_then(|bytes| bytes.trim().parse().ok())
            .unwrap_or(0);
        Some(max.saturating_sub(current.saturating_sub(cached)))
    }

    /// The least of what the machine and each control group (version 2) around
    /// this process have left.
    pub fn free() -> Option<u64> {
        let read = |path: &Path| std::fs::read_to_string(path).ok();
        let machine = read(Path::new("/proc/meminfo")).and_then(|text| meminfo(&text));
        let groups = read(Path::new("/proc/self/cgroup")).unwrap_or_default();
        let own = groups
            .lines()
            .find_map(|line| line.strip_prefix("0::/"))
            .unwrap_or("");
        let root = Path::new("/sys/fs/cgroup");
        let left = root
            .join(own)
            .ancestors()
            .take_while(|path| path.starts_with(root))
            .filter_map(|path| {
                let max = read(&path.join("memory.max"))?;
                let current =
                    read(&path.join("memory.current")).unwrap_or_else(|| String::from("0"));
                let stat = read(&path.join("memory.stat")).unwrap_or_default();
                group(&max, &current, &stat)
            })
            .min();
        machine.into_iter().chain(left).min()
    }

    #[cfg(test)]
    mod tests {
        use super::{group, meminfo};

        #[test]
        fn free_memory_is_read_as_the_kernel_writes_it() {
            let text =
                "MemTotal:       16473220 kB\nMemFree:         1 kB\nMemAvailable:   15390720 kB\n";
            assert_eq!(meminfo(text), Some(15_760_097_280));
            assert_eq!(meminfo("MemTotal: 5 kB\n"), None);
            assert_eq!(
                group("1000\n", "700\n", "anon 600\ninactive_file 100\n"),
                Some(400)
            );
            assert_eq!(group("1000\n", "1200\n", ""), Some(0));
            assert_eq!(group("max\n", "700\n", ""), None);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::{Limit, Source, lower};

    #[test]
    fn a_lower_limit_that_is_set_is_kept() {
        let limit = |bytes, source| Some(Limit { bytes, source });
        assert_eq!(lower(Some(800), None), limit(700, Source::Free));
        assert_eq!(lower(Some(800), Some(701)), limit(700, Source::Free));
        assert_eq!(lower(Some(800), Some(699)), limit(699, Source::Set));
        assert_eq!(lower(None, Some(5)), limit(5, Source::Set));
        assert_eq!(lower(None, None), None);
    }
}

//! The group, the owner, the access control list and the mode of a file that
//! replaces another, for `io.write-file` and for `firth-vm write-replacement`.
//!
//! Whoever makes the new file makes it with mode 600, by an exclusive open.
//! Everything here is done through that descriptor. Nobody but the file's
//! owner can then do more with it than the old file let them when it was last
//! looked at.
//!
//! Who can open the new file, from the first look at the old one to the rename,
//! and what was checked last:
//!
//! 1. While the contents are written: whoever makes it, by its mode 600 and an
//!    empty mask of any list. Nothing else is checked, however long it takes.
//! 2. `keep_permissions` looks at the old file. If it is as at the first look,
//!    the old owner has the new one for a moment, with the mode 600.
//! 3. It looks again, having read the list. Then those whom the old file lets in
//!    can open the new one: first by the list, then by the mode, then its owner.
//! 4. The caller looks for the last time, and renames.
//!
//! So the contents are complete, and the old file has just been looked at, before
//! anybody else can open the new one. What happens in the few system calls between
//! a look and the next one stops the replacement, but whoever opened the new file
//! in them has it open. What happens after the last look is not seen.
//! `write-replacement` takes its first look when it has the contents, and
//! `firth build` takes the last one.
//!
//! A file that replaces none is open from the start to those whom the usual mode
//! lets in, and `rename_new` puts it only where there is no file.

use std::format;
use std::fs::{File, Metadata, Permissions};
use std::io::{Error, ErrorKind, Result};
use std::os::unix::fs::{MetadataExt, PermissionsExt, fchown};
use std::path::Path;
use std::string::String;
use std::vec::Vec;

/// Gives `new` the group and the owner of the file at `old`, where this process
/// may, and then its access control list, or none if it has none, and its mode.
/// Where one of these cannot be done, `new` gets less, so that nobody gains.
/// `was` is what the caller saw at `old`. The set-user-ID and set-group-ID bits
/// go, unless `set_ids` says to keep them and the new file had the old one's
/// owner and group from the start.
///
/// Says why, if the mode is not the old one. An error of kind `WouldBlock`
/// says that the old file has changed since `was`.
pub fn keep_permissions(
    new: &File,
    old: &Path,
    was: &Metadata,
    set_ids: bool,
) -> Result<Option<String>> {
    let unknown = (
        overflow("/proc/sys/kernel/overflowuid"),
        overflow("/proc/sys/kernel/overflowgid"),
    );
    keep_known(new, old, was, set_ids, unknown)
}

#[cfg(test)]
std::thread_local! {
    /// What a test lets happen while the old file's list is read.
    static BEFORE_SECOND_LOOK: core::cell::RefCell<std::boxed::Box<dyn FnMut()>> =
        core::cell::RefCell::new(std::boxed::Box::new(|| {}));
}

/// `keep_permissions`, where the system shows the ids `unknown` for an owner and
/// a group it cannot name.
fn keep_known(
    new: &File,
    old: &Path,
    was: &Metadata,
    set_ids: bool,
    unknown: (Option<u32>, Option<u32>),
) -> Result<Option<String>> {
    check_unchanged(old, was)?;
    // A directory can give its new files its own group, whose members the old
    // file did not let in. What could not be kept is seen in the metadata.
    let made = new.metadata()?;
    let known_group = unknown.1 != Some(was.gid());
    if known_group && made.gid() != was.gid() {
        let _ = fchown(new, None, Some(was.gid()));
    }
    // Whether the owner can be kept decides the mode. But only a file's owner
    // is sure to be allowed to change its list and its mode, so here the
    // file comes back at once, and goes to the old owner at the end.
    let known_owner = unknown.0 != Some(was.uid());
    let other_owner = made.uid() != was.uid();
    if known_owner && other_owner {
        let _ = fchown(new, Some(was.uid()), None);
    }
    let now = new.metadata()?;
    let same_owner = known_owner && was.uid() == now.uid();
    let same_group = known_group && was.gid() == now.gid();
    if now.uid() != made.uid() {
        fchown(new, Some(made.uid()), None)?;
    }

    let list = lists::of(old);
    #[cfg(test)]
    BEFORE_SECOND_LOOK.with_borrow_mut(|happens| happens());
    check_unchanged(old, was)?;
    let refused = keep_list(list, same_owner && same_group, |list| lists::set(new, list));
    let before = was.mode() & 0o7777;
    let mut mode = replacement_mode(before, same_owner, same_group, refused.is_none());
    let kept_from_the_start = same_owner && same_group && !other_owner && made.gid() == was.gid();
    if set_ids && kept_from_the_start && refused.is_none() {
        mode |= before & 0o6000;
    }
    // Where there is a list, the group's bits of the old mode are its mask, so
    // this leaves the mask as it is.
    new.set_permissions(Permissions::from_mode(mode))?;
    if other_owner && same_owner {
        fchown(new, Some(was.uid()), None)?;
    }
    Ok((mode != before).then(|| {
        let why = if let Some(why) = refused {
            why
        } else if mode & 0o777 == before & 0o777 {
            "its set-user-ID, set-group-ID or sticky bit is not kept"
        } else if same_group {
            "its owner could not be kept"
        } else {
            "its group could not be kept"
        };
        format!(
            "its permissions are {mode:03o} and were {before:03o}, so that nobody gains any: {why}"
        )
    }))
}

/// Gives a new file the list of the old one, by `set`, or removes its own if the
/// old one has none. `owned` says that the new file has the group and will have
/// the owner that go with the list. Says why, if this is not done.
///
/// Until the mode is set, no list on the new file lets anybody in: the mode 600
/// made its mask empty. A list that is given brings its own mask.
fn keep_list<E>(
    list: core::result::Result<Option<Vec<u8>>, E>,
    owned: bool,
    set: impl FnOnce(Option<&[u8]>) -> core::result::Result<(), E>,
) -> Option<&'static str> {
    match list {
        Err(_) => Some("its access control list could not be read"),
        Ok(Some(_)) if !owned => {
            Some("it has an access control list, and its owner or group could not be kept")
        }
        Ok(Some(list)) => set(Some(&list))
            .err()
            .map(|_| "its access control list could not be kept"),
        Ok(None) => set(None)
            .err()
            .map(|_| "an access control list from its directory could not be removed"),
    }
}

/// The id the system shows for owners or groups it cannot name, such as those
/// outside a container's user namespace; `setting` is where Linux keeps it. A
/// file that is given to it goes to whoever has the id here, so it counts as one
/// that cannot be kept, also where it is a real one.
fn overflow(setting: &str) -> Option<u32> {
    let shown = std::fs::read_to_string(setting).ok();
    let shown = shown.and_then(|shown| shown.trim().parse().ok());
    cfg!(target_os = "linux").then(|| shown.unwrap_or(65534))
}

/// Gives the new file at `from` the name `to`, if nothing has it. An error of
/// kind `WouldBlock` says that something has. `false` where the system or the
/// file system cannot do this in one step.
#[cfg(target_os = "linux")]
pub fn rename_new(from: &Path, to: &Path) -> Result<bool> {
    use rustix::fs::{CWD, RenameFlags, renameat_with};
    use rustix::io::Errno;
    match renameat_with(CWD, from, CWD, to, RenameFlags::NOREPLACE) {
        Ok(()) => Ok(true),
        Err(Errno::EXIST) => Err(changed()),
        Err(Errno::INVAL | Errno::NOSYS | Errno::OPNOTSUPP) => Ok(false),
        Err(error) => Err(error.into()),
    }
}

/// An error, of kind `WouldBlock`, unless the file at `path` is the one `was`
/// describes, in the same state.
pub fn check_unchanged(path: &Path, was: &Metadata) -> Result<()> {
    match std::fs::symlink_metadata(path) {
        Ok(now) if same_state(was, &now) => Ok(()),
        Err(error) if error.kind() != ErrorKind::NotFound => Err(error),
        Ok(_) | Err(_) => Err(changed()),
    }
}

/// The error that says that the old file is not what it was.
fn changed() -> Error {
    Error::new(ErrorKind::WouldBlock, "what it is to replace has changed")
}

/// Gives the file back to who made it, if it has another owner now.
pub fn take_back(file: &File, maker: u32) {
    if file.metadata().is_ok_and(|now| now.uid() != maker) {
        let _ = fchown(file, Some(maker), None);
    }
}

/// Whether two looks saw one file in one state. The time of the last change of
/// state tells a changed access control list, and another file that has got the
/// number of the old one.
fn same_state(first: &Metadata, second: &Metadata) -> bool {
    let state = |file: &Metadata| {
        (
            (file.dev(), file.ino()),
            (file.mode(), file.uid(), file.gid()),
            (file.ctime(), file.ctime_nsec()),
        )
    };
    state(first) == state(second)
}

/// The mode of a file that replaces one of mode `old`, so that nobody but its
/// owner can do more with it. If the lists are not as they should be (`listed` is
/// false) the file is its owner's alone. Under another group, or another owner, whoever
/// had the rights of the one now has those of everybody, or the reverse, so
/// each gets only what both had.
fn replacement_mode(old: u32, same_owner: bool, same_group: bool, listed: bool) -> u32 {
    let (owner, mut group, mut other) = (old >> 6 & 7, old >> 3 & 7, old & 7);
    if !listed {
        return owner << 6;
    }
    if !same_group {
        group &= other;
        other = group;
    }
    if !same_owner {
        group &= owner;
        other &= owner;
    }
    owner << 6 | group << 3 | other
}

/// POSIX access control lists, as Linux keeps them.
#[cfg(target_os = "linux")]
mod lists {
    use rustix::fs::{XattrFlags, fgetxattr, fremovexattr, fsetxattr, lgetxattr};
    use rustix::io::{Errno, Result};
    use std::fs::File;
    use std::path::Path;
    use std::vec::Vec;

    const NAME: &str = "system.posix_acl_access";
    /// The most bytes Linux keeps under one name (`XATTR_SIZE_MAX`).
    const LONGEST: usize = 65536;

    /// `None` where there is no list, or the file system has no lists.
    fn found<T>(answer: Result<T>) -> Result<Option<T>> {
        match answer {
            Ok(found) => Ok(Some(found)),
            Err(Errno::NODATA | Errno::OPNOTSUPP) => Ok(None),
            Err(error) => Err(error),
        }
    }

    /// The list of the file at `path`, which is not followed if it is a link.
    pub fn of(path: &Path) -> Result<Option<Vec<u8>>> {
        let mut list = std::vec![0; LONGEST];
        let length = found(lgetxattr(path, NAME, list.as_mut_slice()))?;
        Ok(length.map(|length| {
            list.truncate(length);
            list
        }))
    }

    /// Gives the file this list, or none.
    pub fn set(file: &File, list: Option<&[u8]>) -> Result<()> {
        if let Some(list) = list {
            return fsetxattr(file, NAME, list, XattrFlags::empty());
        }
        // An empty buffer asks for the length alone.
        let nowhere: &mut [u8] = &mut [];
        match found(fgetxattr(file, NAME, nowhere))? {
            Some(_) => fremovexattr(file, NAME),
            None => Ok(()),
        }
    }

    #[cfg(test)]
    mod tests {
        use super::{Errno, found};

        #[test]
        fn only_two_answers_say_that_there_is_no_list() {
            assert_eq!(found(Ok(28)), Ok(Some(28)));
            for none in [Errno::NODATA, Errno::OPNOTSUPP] {
                assert_eq!(found::<usize>(Err(none)), Ok(None));
            }
            for error in [Errno::IO, Errno::NOSYS, Errno::PERM, Errno::RANGE] {
                assert_eq!(found::<usize>(Err(error)), Err(error));
            }
        }
    }
}

/// Elsewhere lists are neither read nor kept: `src/runtime/vm/target-spec.md`,
/// Host interface, says what that means.
#[cfg(not(target_os = "linux"))]
mod lists {
    use std::fs::File;
    use std::io::Result;
    use std::path::Path;

    pub fn of(_path: &Path) -> Result<Option<std::vec::Vec<u8>>> {
        Ok(None)
    }

    pub fn set(_file: &File, _list: Option<&[u8]>) -> Result<()> {
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    #[cfg(target_os = "linux")]
    use super::overflow;
    use super::{
        BEFORE_SECOND_LOOK, check_unchanged, keep_known, keep_list, keep_permissions,
        replacement_mode,
    };
    use std::fs::Metadata;
    use std::os::unix::fs::{MetadataExt, OpenOptionsExt, PermissionsExt, chown};
    use std::path::{Path, PathBuf};
    use std::vec;

    #[test]
    fn a_replacement_keeps_the_mode() {
        for mode in [0o600, 0o444, 0o640, 0o644, 0o755, 0o604] {
            assert_eq!(replacement_mode(mode, true, true, true), mode);
        }
        // No set-user-ID, set-group-ID or sticky bit.
        assert_eq!(replacement_mode(0o7755, true, true, true), 0o755);
    }

    #[test]
    fn a_replacement_never_gives_more_than_the_old_file() {
        for (old, same_owner, same_group, listed, new) in [
            (0o640, true, false, true, 0o600),
            (0o604, true, false, true, 0o600),
            (0o664, true, false, true, 0o644),
            (0o640, false, true, true, 0o640),
            (0o466, false, true, true, 0o444),
            (0o644, false, false, true, 0o644),
            (0o644, true, true, false, 0o600),
            (0o4755, true, true, false, 0o700),
            (0o477, false, false, false, 0o400),
        ] {
            assert_eq!(
                replacement_mode(old, same_owner, same_group, listed),
                new,
                "{old:o}"
            );
        }
    }
    /// Whatever goes wrong with a list is said, and leaves the file to its owner.
    #[test]
    fn a_list_that_is_not_as_it_should_be_is_no_success() {
        let list = || Ok(Some(vec![2, 0, 0, 0]));
        assert_eq!(keep_list::<()>(Ok(None), true, |_| Ok(())), None);
        assert_eq!(keep_list::<()>(list(), true, |_| Ok(())), None);
        let mut given = None;
        let kept = keep_list::<()>(list(), true, |list| {
            given = list.map(<[u8]>::to_vec);
            Ok(())
        });
        assert_eq!((kept, given), (None, Some(vec![2, 0, 0, 0])));
        let untouched = |_: Option<&[u8]>| -> Result<(), ()> { panic!("no list is set") };
        assert_eq!(
            keep_list(Err(()), true, untouched),
            Some("its access control list could not be read")
        );
        assert_eq!(
            keep_list(list(), false, untouched),
            Some("it has an access control list, and its owner or group could not be kept")
        );
        assert_eq!(
            keep_list(list(), true, |_| Err(())),
            Some("its access control list could not be kept")
        );
        assert_eq!(
            keep_list(Ok(None), true, |_| Err(())),
            Some("an access control list from its directory could not be removed")
        );
    }

    #[cfg(target_os = "linux")]
    #[test]
    fn the_id_for_whom_the_system_cannot_name_is_known() {
        let setting = "/proc/sys/kernel/overflowgid";
        let shown = std::fs::read_to_string(setting).expect("the setting");
        assert_eq!(
            overflow(setting),
            Some(shown.trim().parse().expect("a number"))
        );
        assert_eq!(overflow("/proc/sys/kernel/no such setting"), Some(65534));
    }

    /// An old file of this mode and a new one of mode 600, in a directory of
    /// their own.
    fn files(name: &str, mode: u32) -> (PathBuf, PathBuf, std::fs::File) {
        let directory =
            std::env::temp_dir().join(std::format!("firth-vm-{name}-{}", std::process::id()));
        std::fs::create_dir_all(&directory).expect("test directory");
        let old = directory.join("old");
        std::fs::write(&old, "old").expect("file");
        set(&old, mode);
        let new = std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .mode(0o600)
            .open(directory.join("new"))
            .expect("file");
        (directory, old, new)
    }

    fn set(path: &Path, mode: u32) {
        let mode = std::fs::Permissions::from_mode(mode);
        std::fs::set_permissions(path, mode).expect("mode");
    }

    fn mode(file: &std::fs::File) -> u32 {
        file.metadata().expect("file").mode() & 0o7777
    }

    /// The new file has the group and the owner already, but here they stand for
    /// some that the system cannot name.
    #[test]
    fn an_id_for_whom_the_system_cannot_name_is_not_kept() {
        for (name, before, owner, group, after) in [
            ("known", 0o664, false, false, 0o664),
            ("group", 0o664, false, true, 0o644),
            ("owner", 0o466, true, false, 0o444),
        ] {
            let (directory, old, new) = files(name, before);
            let was = std::fs::symlink_metadata(&old).expect("file");
            let unknown = (owner.then_some(was.uid()), group.then_some(was.gid()));
            let kept = keep_known(&new, &old, &was, true, unknown);
            let after_all = mode(&new);
            std::fs::remove_dir_all(&directory).expect("test directory");
            assert_eq!(
                kept.expect("permissions").is_some(),
                before != after,
                "{name}"
            );
            assert_eq!(after_all, after, "{name}");
        }
    }

    /// The list that was read may be another file's than the mode, so neither
    /// is given.
    #[test]
    fn a_file_that_changes_while_its_list_is_read_gives_the_new_one_nothing() {
        let (directory, old, new) = files("second-look", 0o644);
        let was = std::fs::symlink_metadata(&old).expect("file");
        BEFORE_SECOND_LOOK.set(std::boxed::Box::new(move || set(&old, 0o600)));
        let refused = keep_permissions(&new, &directory.join("old"), &was, true);
        BEFORE_SECOND_LOOK.set(std::boxed::Box::new(|| {}));
        let after = mode(&new);
        std::fs::remove_dir_all(&directory).expect("test directory");
        let refused = refused.expect_err("the old file has changed").kind();
        assert_eq!(refused, std::io::ErrorKind::WouldBlock);
        assert_eq!(after, 0o600);
    }

    /// `write-replacement` has no other look at the old file after these. The
    /// new one, which has its contents, goes to nobody before the first: neither
    /// to the old group nor to the old owner, for however short a time.
    #[test]
    fn a_file_that_has_changed_gives_the_new_one_nothing() {
        let (directory, old, new) = files("changed", 0o644);
        // A group this user may give a file to, and another owner if it is root.
        let made = new.metadata().expect("file");
        let groups = std::process::Command::new("id").arg("-G").output();
        let groups = std::string::String::from_utf8(groups.expect("id runs").stdout);
        let groups = groups.expect("numbers");
        let other = (groups.split_whitespace())
            .filter_map(|group| group.parse().ok())
            .find(|group| *group != made.gid());
        let (owner, other) = if made.uid() == 0 {
            (Some(1234), Some(4321))
        } else {
            (None, other)
        };
        if let Some(other) = other {
            chown(&old, owner, Some(other)).expect("chown");
        }
        let was = std::fs::symlink_metadata(&old).expect("file");
        set(&old, 0o600);
        let refused = keep_permissions(&new, &old, &was, true);
        let after = new.metadata().expect("file");
        std::fs::remove_file(&old).expect("file");
        let gone = check_unchanged(&old, &was);
        std::fs::remove_dir_all(&directory).expect("test directory");
        let kind = |error: std::io::Error| error.kind();
        assert_eq!(refused.map_err(kind), Err(std::io::ErrorKind::WouldBlock));
        // Nor has it been given and taken back: that would change its time.
        let state = |file: &Metadata| {
            let time = (file.ctime(), file.ctime_nsec());
            (file.mode() & 0o7777, file.uid(), file.gid(), time)
        };
        assert_eq!(state(&after), state(&made));
        assert_eq!(gone.map_err(kind), Err(std::io::ErrorKind::WouldBlock));
    }
}

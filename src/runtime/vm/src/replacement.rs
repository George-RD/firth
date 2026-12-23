//! `firth-vm write-replacement`: makes the file that `firth build` then puts
//! in place of a built program.
//!
//! The file is new, and everything is done through the descriptor that made
//! it, so nothing put at its name meanwhile is written to, waited for or
//! changed. It lets nobody but its owner do more than the file it is to replace
//! did when it was last looked at, just before the end.

use std::ffi::OsString;
use std::fs::OpenOptions;
use std::io::{Error, Result};
use std::os::unix::fs::OpenOptionsExt;
use std::path::Path;

use firth_vm::replaced::keep_permissions;

use crate::{complain, usage};

/// `write-replacement <new path> <old path>`, with the bytes on standard
/// input. It neither renames nor removes a file. When it succeeds and the new
/// file has not all the permissions of the old one, one line on standard error
/// says why.
pub fn write_replacement(args: &[OsString]) -> u8 {
    let [new, old] = args else {
        return usage();
    };
    match replacement(Path::new(new), Path::new(old)) {
        Ok(None) => 0,
        Ok(Some(note)) => complain(&note, 0),
        Err(error) => complain(
            &format!(
                "cannot make the new file {}: {error}",
                new.to_string_lossy()
            ),
            1,
        ),
    }
}

fn replacement(new: &Path, old: &Path) -> Result<Option<String>> {
    // Exclusive: a file, link, pipe or device at this name is an error, and is
    // not opened. The mode bounds what a default access control list of the
    // directory gives, so until the end the file is its owner's alone.
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(new)?;
    std::io::copy(&mut std::io::stdin().lock(), &mut file)?;

    // The old file is only looked at: opening it would wait if a pipe had
    // taken its place.
    let was = std::fs::symlink_metadata(old)?;
    if !was.is_file() {
        return Err(Error::other("what it is to replace is not a file"));
    }
    keep_permissions(&file, old, &was, false)
}

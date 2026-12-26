"""Shows that the tests of the memory limit reject a VM where it is broken.

Puts one defect at a time into a copy of the VM in a new directory, and runs the test
that must fail for it: held_memory_planted.py [<name of a defect>...]. The test is one
of `held_memory.rs`, which run programs, unless `TARGETS` says where it is."""
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

VM = Path(__file__).resolve().parent.parent
ENDLESS = "an_endless_program_is_stopped_near_its_limit"
COUNT = "what_is_allocated_is_counted_and_given_back"
CHURN = "values_made_and_dropped_in_each_round_do_not_add_up"
VERSIONS = "versions_of_a_kept_sequence_do_not_add_up"
TWICE = "a_deep_value_that_is_held_twice_at_each_level_is_dropped"
LET_GO = "memory_that_was_let_go_is_there_when_it_is_needed"
NO_SPACE = "a_sequence_without_address_space_ends_the_run"
ASKS = "an_operation_on_a_sequence_counts_what_it_asks_for"
SLICES = "a_slice_needs_no_more_than_its_items"
SPARE = "a_slice_keeps_no_room_to_spare"
IDLE = "a_program_that_makes_nothing_more_has_what_waits_freed"
UNWRITTEN = "memory_that_is_allocated_and_not_written_is_held"
# On macOS no program shows a defect of the count each time: that takes memory which is
# used again without a new charge, and whether the system charges it again is not certain.
TARGETS = {
    COUNT: ["-p", "firth-vm-macos-memory", "--lib"],
    UNWRITTEN: ["--bin", "firth-vm"],
    ASKS: ["--lib"],
    IDLE: ["--lib"],
    SPARE: ["--lib"],
}
# The file, what is replaced in it and by what, the test, and what it then says: with
# another allocator another program can be the first to go past.
DEFECTS = {
    "the limit is not set": (
        "src/memory_limit.rs",
        "    firth_vm::held_memory()?;\n    firth_vm::limit_held_memory(bytes);\n",
        "    firth_vm::held_memory()?;\n",
        ENDLESS, "frames: firth: step-limit"),
    "a check does not look at real memory": (
        "src/memory.rs", "    held_memory_fits(bytes) && (", "    (",
        ENDLESS, "nested: firth: step-limit", "texts held 1."),
    "a file is read whole before it is counted": (
        "src/host_real.rs", "    let size = file.metadata()",
        "    std::io::Read::read_to_end(&mut file, out)?;\n    let size = file.metadata()",
        "a_file_larger_than_the_limit_is_not_read_whole", "of its limit"),
}
DEFECTS.update({
    "what is freed does not follow the blocks that are made": (
        "src/memory.rs", "    pay_for(bytes);\n    #[cfg(test)]", "    #[cfg(test)]",
        CHURN, "integers: "),
    "a block that stays is paid for as if it were freed": (
        "src/garbage.rs", "            left.take(1);\n            if shared {",
        "            left.take(9);\n            if shared {",
        VERSIONS, "KiB more"),
    "the last reference to a value is dropped with the others": (
        "src/garbage.rs", "        while slots.pop_if(|slot| !has_parts(slot)).is_some() {}\n",
        "        if !slots.iter().any(has_parts) {\n            slots.clear();\n        }\n",
        TWICE, "quotations: "),
    "a pause frees nothing": (
        "src/production_run.rs", "            pay(UNITS_AT_PAUSE);\n", "", IDLE, "something waits"),
    "a slice keeps what it hides": (
        "src/chunks.rs", "            && !has(Defect::HidesMuch)", "            && false",
        SLICES, "versions Int: "),
})
if sys.platform == "darwin":
    # Room is counted there when it is made, so the three for Linux hardly matter.
    DEFECTS["only the footprint counts"] = (
        "src/memory.rs", ".map(|held| held.max(firth_vm_macos_memory::allocated()))", "",
        UNWRITTEN, "with 256 MiB more allocated")
    DEFECTS["a large block counts without the rest of its last page"] = (
        "macos-memory/src/lib.rs", "if size > SMALL { PAGE } else { 16 }", "16",
        COUNT, "left: 33008\n right: 49152")
else:
    DEFECTS.update({
        "the leaves of integers are lost": (
            "src/chunks.rs",
            "            fn free_leaf(_: Rc<Self::Leaf>, _: &mut Waiting, left: &mut Units) {\n",
            "            fn free_leaf(leaf: Rc<Self::Leaf>, _: &mut Waiting, left: &mut Units) {\n"
            "                core::mem::forget(leaf);\n",
            "address_space_between_kept_values_is_needed_once_more", "memory-limit at"),
        "a large growth is not checked first": (
            "src/memory.rs", "    large_fits(room)?;\n", "",
            ENDLESS, "of its limit"),
        "counted memory is not looked at": (
            "src/memory.rs", "            waiting_or(|| can_be_held(left))?;\n            COUNTED", "            let _ = left;\n            COUNTED",
            NO_SPACE, "doubled in "),
        "a check does not ask for what it is made for": (
            "src/memory.rs", "let left = bytes.saturating_add(MEMORY_LEFT);", "let left = MEMORY_LEFT;",
            NO_SPACE, "doubled in "),
        "the branches that a cut copies are not counted": (
            "src/chunks.rs", "(3 * self.levels() + 1) * BRANCH_BLOCK + 1024", "1024",
            ASKS, " kind 3: ", " kind 4: "),
        "what a cut in one block lets go of is not counted": (
            "src/chunks.rs", "(items.len() - (end - start)).saturating_sub(1)", "0",
            ASKS, " kind 3: "),
        "what a cut lets go of in its first leaf is not counted": (
            "src/chunks.rs", "(start - from).saturating_sub(1) * item + self.shared_bytes(start)",
            "self.shared_bytes(start)", ASKS, " kind 3: "),
        "the smaller block that a cut moves its last items to is not counted": (
            "src/chunks.rs", "less_room(capacity, end - in_tree.max(start)).unwrap_or(0)", "0 * capacity * in_tree",
            ASKS, " kind 3: "),
        "a slice keeps the whole block that its leaves were filled in": (
            "src/chunks.rs", "                if end - place < Self::LEAF {\n", "                if false {\n",
            SPARE, "left: "),
        "the list of the root is not counted": (
            "src/chunks.rs", "if children > root.capacity() {", "if false {",
            ASKS, " kind 0: ", " kind 1: "),
        "a write into room that was there is not counted": (
            "src/memory.rs", "if written > SMALL_PER_STEP {", "if false {",
            "a_write_into_room_that_was_there_counts", "room: 1."),
        "a large write into room that was there need not fit": (
            "src/memory.rs", "            large_fits(written)?;\n", "",
            "a_large_write_into_room_that_was_there_must_fit", "large write held 1."),
        "a reading that fails is taken for one that fits": (
            "src/memory.rs", "held_memory().is_some_and(", "held_memory().is_none_or(",
            "a_reading_that_fails_ends_the_run", "left: [\"refused\", \"finished\"]"),
        "a check fails though there is memory that was let go": (
            "src/garbage.rs", "    while !fits() {\n",
            "    if !fits() {\n        return Err(VmError::AllocationFailure);\n    }\n    while !fits() {\n",
            LET_GO, "in 93 MiB: firth: memory-limit"),
        "a text that only garbage holds too is copied": (
            "src/production_run.rs", "settle(|| Rc::strong_count(bytes) > 1,", "settle(|| false,",
            LET_GO, "a text that garbage holds in 135 MiB: firth: memory-limit"),
    })

failed = False
for name in sys.argv[1:] or DEFECTS:
    file, old, new, test, *says = DEFECTS[name]
    with tempfile.TemporaryDirectory(prefix="firth-planted-") as directory:
        copy = Path(directory) / "vm"
        shutil.copytree(VM, copy, ignore=shutil.ignore_patterns("target"))
        source = (copy / file).read_text()
        assert source.count(old) == 1, f"{name}: {file} has changed"
        (copy / file).write_text(source.replace(old, new))
        ran = subprocess.run(
            ["cargo", "test", "--locked", *TARGETS.get(test, ["--test", "held_memory"]), test], cwd=copy,
            env={**os.environ, "CARGO_TARGET_DIR": str(VM / "target" / "planted")},
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    rejected = ran.returncode != 0 and "test result: FAILED. 0 passed; 1 failed" in ran.stdout \
        and any(text in ran.stdout for text in says)
    print(f"{'rejected' if rejected else 'NOT REJECTED'}: {name}", flush=True)
    if not rejected:
        failed = True
        print(ran.stdout[-4000:])
sys.exit(failed)

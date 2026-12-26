---
node: firth.runtime.vm
status: open
created: 2026-12-26
---

# The room asked for blocks of a sequence is too little for musl's allocator

## Goal

An operation that makes many blocks of a sequence counts their bytes first, and the check
asks for that much and 16 MiB (`src/runtime/vm/src/memory.rs`, fact 2). It takes a block to
cost what it holds and 16 bytes. With glibc a leaf of 8,208 bytes costs 8,218. With musl it
costs 9,378 (16,384 of them measured by the growth of the address space). So the leaves of a
copy of 128 MiB take 18 MiB more than their count, which is more than the 16 MiB asked for
beside it. The process can then end by a signal where the run should end with status 70,
and output that is still buffered is lost.

`a_sequence_without_address_space_ends_the_run` in `tests/held_memory.rs` shows it on
`x86_64-unknown-linux-musl`. It runs the program that doubles a sequence at limits of 60 to
77.5 MiB and 290 to 295.5, by half MiB, and fails at the last. A sweep by hand of the same
program from 280 to 309.5 MiB (60 limits) ended by a signal at 295.5, 296 and 296.5. To
repeat it, change `580..592` in that test, which is in half MiB, to `560..620`:

    cargo test --locked --target x86_64-unknown-linux-musl --test held_memory \
        a_sequence_without_address_space

On main, where a sequence was one block, the same image ended with status 70 at all 60. CI
does not build for musl.

## Acceptance criteria

- The room asked for covers what the allocator takes for a block, or a decision says
  which allocators the VM is for.
- Unless that decision leaves musl out, the test passes on `x86_64-unknown-linux-musl`, with its
  limits as they are.
- What a leaf costs with the allocator of macOS is measured. There a large copy could pass
  the limit of `--memory` in the same way. This was not looked at.

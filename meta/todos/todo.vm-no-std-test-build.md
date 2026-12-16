---
node: firth.runtime.vm
status: open
created: 2026-12-16
---

# The VM's unit tests do not compile without the `std` feature

`cargo build --locked --no-default-features` builds the crate, but its unit
tests do not compile in that mode:

```text
$ cd src/runtime/vm && cargo test --no-default-features --lib --no-run
error: cannot find macro `format` in this scope
   --> src/tests_adapter_payloads.rs:477:19
error: cannot find macro `format` in this scope
   --> src/tests_adapter_payloads.rs:472:17
```

Both uses are in `a_run_past_the_trace_limit_reports_every_step`, which has
been on `main` since 123d940 (2 October 2026). `src/tests.rs` imports
`alloc::vec` but not `alloc::format`, and the test is compiled in both
modes. In that mode CI builds and runs only the `ingress` and `bounds`
integration tests (`check_runtime_ingress.py` and `check_runtime_bounds.py`
with `--no-default-features`), never the library's unit tests, so nothing
reports it. Found while reviewing the production
executor PR (`todo.vm-production-executor`), which does not change it.

## Done when

`cargo test --locked --no-default-features --lib` compiles and passes, and CI
runs it, so the `alloc`-only build of the tests cannot break unnoticed again.

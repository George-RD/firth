#![cfg_attr(not(feature = "std"), no_std)]
#![forbid(unsafe_code)]

//! Bounded decoder and bootstrap executor for the frozen Firth v0.1 image.
//! The wire format here is the canonical format in `target-spec.md` §7.

extern crate alloc;

#[cfg(feature = "std")]
extern crate std;

use alloc::{boxed::Box, rc::Rc, string::String, string::ToString, sync::Arc, vec, vec::Vec};

const MAX_INSTRUCTIONS: u64 = 4096;
const MAX_BYTES: usize = 1 << 20;
const MAX_NESTING: usize = 32;
const MAX_WORD_TYPE_NESTING: usize = 32;
const DIGEST_BYTES: usize = 32;
pub const DEFAULT_FUEL: u64 = 100_000;
/// The largest fuel budget the adapter and the CLI accept. Execution cost
/// grows with the budget, but the trace does not: see `MAX_TRACE_EVENTS`.
pub const MAX_FUEL: u64 = 1_000_000;
/// The most trace events an execution records. Later steps still run, are
/// charged and are counted in the cost report; only their events are not
/// kept, so a trace holds at most `MAX_TRACE_EVENTS` events of at most
/// `MAX_CALL_DEPTH` frames each whatever the fuel budget. The reference
/// interpreter keeps the same prefix, and the gate compares the two prefixes.
pub const MAX_TRACE_EVENTS: usize = 4096;
/// The deepest administrative call-frame stack the hosted executor admits.
/// Entering one more frame traps with `resource-fault/call-depth-exceeded`
/// instead of exhausting the native stack. This is a hosted-VM bound that the
/// reference interpreter does not have: a deeper program is a one-sided trap.
pub const MAX_CALL_DEPTH: usize = 256;
/// The most bytes the CLI reads from an image file or from `vm-run` stdin.
/// Equal to the wire decoder's own bound, so an oversize input is classified
/// as `InputTooLarge` rather than buffered first.
pub const MAX_INPUT_BYTES: usize = MAX_BYTES;
/// The JSON nesting bound of the adapter transport. A level-`k` quotation
/// object sits at JSON depth `3k + 3` and its literal operands at `3k + 6`, and
/// a sequence in one nests `MAX_VALUE_TYPE_NESTING` deeper at most, with two
/// more for a text that is not UTF-8 (`{"bytes": [...]}`), so this admits every
/// structure the sealed-image decoder admits
/// (`MAX_NESTING`). Beyond that depth the two bounds overlap: a quotation past
/// 32 levels is refused by the transport or by the decoder depending on the
/// operands it carries, so both refuse and only the stable code differs.
const MAX_TRANSPORT_NESTING: usize = 3 * MAX_NESTING + 8 + MAX_VALUE_TYPE_NESTING + 2;

#[cfg(all(feature = "std", unix))]
#[doc(hidden)]
pub mod replaced;

include!("types.rs");
include!("host.rs");
include!("prim_key.rs");
include!("data.rs");
#[cfg(feature = "std")]
include!("host_real.rs");
include!("fixtures.rs");
include!("decode.rs");
include!("word_resolver.rs");
include!("execute.rs");
include!("execute_steps.rs");
include!("production.rs");
include!("production_run.rs");
#[cfg(test)]
include!("production_check.rs");
include!("resource_bounds.rs");
include!("validation.rs");
include!("syntax.rs");
include!("encoding.rs");
include!("image_encoding.rs");
include!("conformance.rs");
include!("conformance_render.rs");
include!("conformance_observe.rs");
include!("json.rs");
include!("adapter.rs");
include!("adapter_request.rs");
include!("adapter_response.rs");
include!("world_json.rs");

#[cfg(feature = "std")]
include!("image_types.rs");
#[cfg(feature = "std")]
include!("image_bounds.rs");
#[cfg(feature = "std")]
include!("image_patch.rs");
#[cfg(feature = "std")]
include!("image_store.rs");

#[cfg(test)]
mod tests {
    include!("tests.rs");
}

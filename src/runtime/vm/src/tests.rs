use super::*;
use alloc::vec;

include!("tests_basic.rs");
include!("tests_prim_key.rs");
include!("tests_execution.rs");
include!("tests_conformance.rs");
include!("tests_fixtures.rs");
include!("tests_reference_conformance.rs");
include!("tests_adapter.rs");
include!("tests_adapter_payloads.rs");
include!("tests_capture_cost.rs");
include!("tests_text.rs");

#[cfg(feature = "std")]
include!("tests_image.rs");
#[cfg(feature = "std")]
include!("tests_patch_validation.rs");
#[cfg(feature = "std")]
include!("tests_image_concurrency.rs");
#[cfg(feature = "std")]
include!("tests_production.rs");
#[cfg(feature = "std")]
include!("tests_data.rs");
#[cfg(feature = "std")]
include!("tests_production_sharing.rs");
#[cfg(feature = "std")]
include!("tests_production_memory.rs");
#[cfg(feature = "std")]
include!("tests_chunks.rs");
#[cfg(feature = "std")]
include!("tests_production_fuzz.rs");
#[cfg(feature = "std")]
include!("tests_production_fast.rs");
#[cfg(feature = "std")]
include!("tests_nodes.rs");
#[cfg(feature = "std")]
include!("tests_world.rs");
#[cfg(feature = "std")]
include!("tests_host_real.rs");

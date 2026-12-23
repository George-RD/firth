// Agreement between the production executor and the conformance executor,
// for unit tests only. `execute_diagnostic_entry` and `execute_report_entry`
// call these after every conformance run, so each unit test that runs an
// image is also an agreement test; `tests_production.rs` adds a corpus of
// whole programs and the planted defects the comparison must reject.

/// The verdict of one comparison. `OneSided` names a conformance outcome the
/// production executor is designed not to reproduce: the 256-frame
/// call-depth bound, which it does not have, and an allocation failure that
/// a test induced with the conformance executor's allocation budget.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Agreement {
    Agree,
    OneSided(&'static str),
}

// How many runs the hooks have compared on this thread, agreeing or
// one-sided. Per thread, so a test reads only its own runs while other tests
// run in parallel.
#[cfg(feature = "std")]
std::thread_local! {
    static CROSS_CHECKS: core::cell::Cell<usize> = const { core::cell::Cell::new(0) };
}

#[cfg(feature = "std")]
std::thread_local! {
    /// While set, the value stack of the production executor cannot grow, as
    /// when memory has run out.
    static NO_STACK_GROWTH: core::cell::Cell<bool> = const { core::cell::Cell::new(false) };
}

fn refuses_growth() -> bool {
    #[cfg(feature = "std")]
    return NO_STACK_GROWTH.with(core::cell::Cell::get);
    #[cfg(not(feature = "std"))]
    false
}

fn count_cross_check() {
    #[cfg(feature = "std")]
    CROSS_CHECKS.with(|count| count.set(count.get() + 1));
}

// How many times each fast path ran on this thread (`"fast"`), and how each
// primitive that fell back to its handler ended (`"done"`, or the code of its
// trap).
#[cfg(feature = "std")]
type FastCounts = alloc::collections::BTreeMap<(FastPrim, &'static str), u64>;

#[cfg(feature = "std")]
std::thread_local! {
    static FAST_COUNTS: core::cell::RefCell<FastCounts> =
        const { core::cell::RefCell::new(FastCounts::new()) };
}

fn count_fast(op: FastPrim, outcome: &'static str) {
    #[cfg(feature = "std")]
    FAST_COUNTS.with(|counts| *counts.borrow_mut().entry((op, outcome)).or_default() += 1);
    #[cfg(not(feature = "std"))]
    let _ = (op, outcome);
}

// How often each fused instruction ran as one (`true`) and apart.
#[cfg(feature = "std")]
type FusedCounts = alloc::collections::BTreeMap<(&'static str, bool), u64>;

#[cfg(feature = "std")]
std::thread_local! {
    static FUSED_COUNTS: core::cell::RefCell<FusedCounts> =
        const { core::cell::RefCell::new(FusedCounts::new()) };
}

fn count_fused(kind: &'static str, fused: bool) {
    #[cfg(feature = "std")]
    FUSED_COUNTS.with(|counts| *counts.borrow_mut().entry((kind, fused)).or_default() += 1);
    #[cfg(not(feature = "std"))]
    let _ = (kind, fused);
}

/// The production limits that mirror a conformance fuel budget: the step
/// limit is the fuel, so a fuel-exhausted run is compared at the same point.
fn limits_for_fuel(fuel: u64) -> ProductionLimits {
    ProductionLimits {
        max_steps: Some(fuel),
        ..ProductionLimits::default()
    }
}

fn production_cost_of(cost: &CostReport) -> ProductionCost {
    ProductionCost {
        steps: cost.instructions,
        total: cost.total,
        kernel: cost.kernel_total(),
        word_entries: cost.word_entries,
        primitives: cost.primitives,
    }
}

fn same<T: PartialEq + core::fmt::Debug>(
    field: &str,
    conformance: T,
    production: T,
) -> Result<(), String> {
    if conformance == production {
        Ok(())
    } else {
        Err(alloc::format!(
            "{field}: conformance {conformance:?}, production {production:?}"
        ))
    }
}

/// Compares a production run with the conformance outcome of the same
/// image, entry, initial stack and fuel: the same status, the same trap
/// code, the same final stack, the same costs (kernel cost included) and the
/// same number of calls of the host. (The worlds a run leaves are the hosts',
/// so whoever ran the two compares those.) A fuel-exhausted conformance run must be a
/// step-limit stop at the same stack and cost. Where the production
/// executor reports a trap location, it must be the conformance location; it
/// may omit one only where the conformance executor has none too, or for a
/// trap the production executor found when a frame or the run ended
/// (`ProductionReport::unlocated_at_end`: an unconsumed linear capture, a
/// failed `dip` restore, a linear value left at the end), whose code must
/// then be the conformance one.
fn compare_production(
    conformance: &ExecutionOutcome,
    production: &ProductionReport,
    budgeted: bool,
) -> Result<Agreement, String> {
    match conformance {
        ExecutionOutcome::Complete(report) => {
            same("status", &ProductionStatus::Complete, &production.status)?;
            same("stack", &report.stack, &production.stack)?;
            same("cost", production_cost_of(&report.cost), production.cost)?;
            same("io_ops", report.io_ops, production.io_ops)?;
            Ok(Agreement::Agree)
        }
        ExecutionOutcome::Trap(trap) => {
            if budgeted && trap.error == VmError::AllocationFailure {
                return Ok(Agreement::OneSided("allocation-budget"));
            }
            if trap.error == VmError::CallDepthExceeded {
                return Ok(Agreement::OneSided("call-depth"));
            }
            match (&trap.error, &production.status) {
                (VmError::FuelExhausted, ProductionStatus::Limit(ProductionLimit::Steps)) => {}
                (
                    error,
                    ProductionStatus::Trap {
                        error: found,
                        location,
                    },
                ) if error == found => {
                    match location {
                        Some(location) => {
                            same("location", trap.location.as_ref(), Some(location))?;
                        }
                        // Only a trap found when a frame or the run ends has
                        // no faulting instruction.
                        None if trap.location.is_some() && !production.unlocated_at_end => {
                            return Err(alloc::format!(
                                "location: conformance {:?}, production none for {error:?}",
                                trap.location
                            ));
                        }
                        None => {}
                    }
                }
                (error, status) => {
                    return Err(alloc::format!(
                        "status: conformance trapped with {error:?}, production ended {status:?}"
                    ));
                }
            }
            same("stack", &trap.stack, &production.stack)?;
            same("cost", production_cost_of(&trap.cost), production.cost)?;
            same("io_ops", trap.io_ops, production.io_ops)?;
            Ok(Agreement::Agree)
        }
    }
}

/// The hook in `execute_diagnostic_entry`. It panics on a disagreement, so
/// the unit test that ran the image fails.
fn production_cross_check(
    image: &Image,
    entry: &str,
    initial_stack: Vec<Value>,
    fuel: u64,
    registry: &PrimitiveRegistry,
    budgeted: bool,
    conformance: &ExecutionOutcome,
) {
    let production =
        execute_production(image, entry, initial_stack, registry, limits_for_fuel(fuel));
    match compare_production(conformance, &production, budgeted) {
        Ok(_) => {
            count_cross_check();
        }
        Err(mismatch) => panic!("the production executor disagrees on `{entry}`: {mismatch}"),
    }
}

/// The hook in `execute_report_entry`, whose error carries no stack: the
/// status and trap code must agree, and on success everything does.
fn production_cross_check_report(
    image: &Image,
    entry: &str,
    initial_stack: Vec<Value>,
    fuel: u64,
    registry: &PrimitiveRegistry,
    conformance: &Result<ExecutionReport, VmError>,
) {
    let production =
        execute_production(image, entry, initial_stack, registry, limits_for_fuel(fuel));
    let verdict = match conformance {
        Ok(report) => compare_production(
            &ExecutionOutcome::Complete(report.clone()),
            &production,
            false,
        ),
        Err(VmError::CallDepthExceeded) => Ok(Agreement::OneSided("call-depth")),
        Err(error) => match (error, &production.status) {
            (VmError::FuelExhausted, ProductionStatus::Limit(ProductionLimit::Steps)) => {
                Ok(Agreement::Agree)
            }
            (error, ProductionStatus::Trap { error: found, .. }) if error == found => {
                Ok(Agreement::Agree)
            }
            (error, status) => Err(alloc::format!(
                "status: conformance failed with {error:?}, production ended {status:?}"
            )),
        },
    };
    match verdict {
        Ok(_) => {
            count_cross_check();
        }
        Err(mismatch) => panic!("the production executor disagrees on `{entry}`: {mismatch}"),
    }
}

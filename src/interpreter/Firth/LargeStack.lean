/-!
Running a command on a thread with a large native stack.

A value of a declared type that names itself nests as deep as a program builds
it, and the Lean functions over a value (its typing, its equality, its encoding
and its JSON) recurse into it, as their proofs do. The 8 MiB stack of the main
thread holds some tens of thousands of levels. A run of at most 1,000,000 steps
can build more than that, so the hosts run on a thread of this size instead,
which the system backs with memory only as far as it is used.
-/

namespace Firth

/-- Sets the size in bytes of the stack of the threads started from here on. It
is a function of Lean's runtime, declared here since the module that declares it
(`Lean.Shell`) is the whole of Lean's command line. -/
@[extern "lean_internal_set_thread_stack_size"]
private opaque setThreadStackSize (size : USize) : BaseIO Unit

/-- 8 GiB of address space. -/
private def largeStack : USize := 8 * 1024 * 1024 * 1024

/-- What Lean gives a thread when nothing else is asked for. -/
private def usualStack : USize := 8 * 1024 * 1024

/-- Runs `action` on a thread of its own with a stack of 8 GiB. -/
def onLargeStack (action : IO α) : IO α := do
  setThreadStackSize largeStack
  let task ← IO.asTask action .dedicated
  setThreadStackSize usualStack
  IO.ofExcept (← IO.wait task)

end Firth

import Lean.Data.Json
import agent.Firth.Cli.Compare
import agent.Firth.Cli.Pipeline
import agent.Firth.Cli.Render
import agent.Firth.Cli.Cases

/-!
The `firth` command: `check`, `build`, `run`, `test`, `help` and `--version`.

The host's part is the one the specification gives it: read files, start the
executors, print what they answer. Checking, compiling and running are the
elaborator's, the compiler's and the executors'.
-/

namespace Firth.Cli

open Lean
open Firth.Cli.Compare
open Firth.Cli.Pipeline
open Firth.Agent.Sources (Home home)

def version : String := "0.1.0"

/-! ## Exit statuses -/

/-! One table serves every mode. When `run` runs a program, a word that takes
the `World`, the program's own status passes through as 1 to 63, and 74 is a
host error; nothing else gives them, so no status of `firth`'s own collides
with a program's. 141 means a write to standard output failed
because it was closed, in every mode. -/

def exitOk : UInt32 := 0
def exitUsage : UInt32 := 64
def exitRefused : UInt32 := 65
def exitCaseFailed : UInt32 := 66
def exitDisagreed : UInt32 := 67
def exitToolFailure : UInt32 := 69
def exitTrapped : UInt32 := 70
def exitStdoutClosed : UInt32 := 141

def helpText : String := "firth " ++ version ++ ": check, build, run and test Firth programs

Usage:
  firth check <file> [--root <dir>] [--stdlib <dir>] [--json]
  firth build <file> [--entry <word>] [-o <image>] [--root <dir>]
              [--stdlib <dir>] [--vm <path>]
  firth run <image> [--fuel <n>] [--memory <MiB>] [--vm <path>] [-- <arg>...]
  firth run <file> [--entry <word>] [--fuel <n>] [--memory <MiB>] [--root <dir>]
            [--stdlib <dir>] [--vm <path>] [-- <arg>...]
  firth run <file> --entry <word> [--stack <json>] [--fuel <n>] [--memory <MiB>]
            [--root <dir>] [--stdlib <dir>] [--vm <path>]
  firth test <case-file> [--trace] [--root <dir>] [--stdlib <dir>] [--vm <path>]
  firth help | --help | -h
  firth --version

check   Checks the program and every file it imports, then compiles every
        word, so a word the compiler refuses (such as one holding an integer
        past 64 bits) is reported too. Everything is printed on stdout. A checker error or
        warning is printed with its file, line, column, source line and caret,
        message, hint and diagnostic code, and its word, expected and actual
        stack where it has them. A compiler refusal has no position yet: it
        names the file and word, the message and the code. Warnings do not
        fail the check. Those of imported files are counted in one line,
        which says how to see them; --json has them all. A generic word (one with type variables, or a
        `^linear` quotation parameter) is checked once, for whatever type
        or quotation usage a caller may choose, and compiled for each choice
        the program makes.
        Compiling a word also types it by the rules of the kernel, with a
        checker that is proved sound. A word that only this check refuses
        (firth.compile.kernel-check-refused) shows a defect of the toolchain and
        not an error in the program: please report it.
        --json prints, compact on one line on stdout, the checker's answer
        (its diagnostic envelopes) or the compiler's answer (its
        compile_error), or on success
        {\"command\":\"check\",\"status\":\"success\",\"warnings\":[...],\"words\":[...]},
        and exits 65 on a refusal. It names a word as the text does: as its
        file writes it, with the file (`helper@lib/math.firth`) when that is
        another one's private word, or the root has one of the same name.

build   Checks and compiles a program once and writes it to one file, which
        `firth run <image>` runs without its source, and without checking or
        compiling again. <word> is `main` when --entry is left out, and must
        be a program (see run). Without -o the file is <name>.image beside
        <name>.firth. It holds everything the program needs but the VM. The
        same source under the same source root gives the same bytes. The file
        holds the path from that root of each file with words it does not
        export, unless that is the program's own file and exports nothing; so
        before you share it, do not give a --root above the project, whose
        directories' names would be in it (with --root /, the whole path). It is
        written whole or not at all, and -o never replaces a file that is not
        itself a built program (64), so never a source. A file put there
        during the build is kept too (69), except in the moment between the
        last look at a built program and its replacement, or on a file system
        without hard links. Of two builds over one built program the later
        wins. A name for the output that is not UTF-8, or holds U+FFFD, is
        refused (64).
        To replace a built program it runs firth-vm (see --vm under Options for
        how it is found), which gives the new file the old one's
        permissions, access control list, group and owner, and nobody
        else more than they had. Where the owner cannot be kept, the
        file is then the builder's, who has the owner's permissions. The
        lists are Linux's POSIX ones; others are not seen. Where a list
        cannot be kept, or its directory's removed, the file becomes its
        owner's alone. Where the group cannot be kept, the new group and
        everybody else get only what both the old group and everybody
        else had. Where the owner cannot, neither gets more than the old
        owner had. A line on stderr says when the permissions are not
        the old ones.
        A built program runs only on a firth-vm with the same image format
        and primitives; another version is refused by name (65).
        The VM checks that the file is a sound image and that its entry has
        the type of a program, but not that its code came from checked
        source: run a built program only if you trust who gave it to you.

run     Checks and compiles the program and runs <word> on the Rust VM. What
        it does then depends on the type of the word.

        A program is a word of type ( World^linear -- World^linear ) or
        ( World^linear -- World^linear Int ). It reads this command's standard
        input, the arguments after `--` and files, and writes to its standard
        output and error (`prim io.read-line` and the other `io` primitives):
            echo hello | firth run wc.firth
        <word> is `main` when --entry is left out. The Int is the exit status,
        0 to 63. A program has no time limit, and no step limit unless --fuel
        gives one. The program gets the exact bytes of each argument. Where
        there is no /proc/self/cmdline, one that is not UTF-8, or that holds
        U+FFFD, is refused (64).

        Any other word needs --entry and runs on a stack: run
        prints the final stack as one JSON array, bottom to top. --stack gives
        the starting stack the same way (default []): integers, true/false,
        strings (a Text, its UTF-8 bytes) or {\"bytes\": [...]} for a Text of
        any bytes, null (the value of Unit), and arrays of values of one type,
        arrays among them (a Seq). A record is an object of its fields,
        {\"item\": \"pen\", \"quantity\": 3}, and a variant an object of its case,
        whose payload is the field `value`: {\"some\": {\"value\": 7}}, or
        {\"none\": {}} for a case without one. A string with a lone surrogate escape names
        no bytes and is refused. A Text
        result prints as a string when its bytes are UTF-8, otherwise as
        {\"bytes\": [...]}. It runs the VM only, not
        the Lean executors; use `firth test` to compare them. The stack is
        printed on stdout; a refusal, a trap and every error go to stderr.
        A malformed answer from the VM is a tool failure.
        The run has no time limit, and no step limit unless --fuel gives one,
        so interrupt a word that never ends. The VM, with every process it
        started that stays in its process group, is killed when it is done, when
        firth is interrupted, or once its answer or error output is larger than
        1/100 of the free memory, or 1/320 of what a `ulimit` leaves firth
        itself, or 64 MiB where neither the system nor the VM says. On
        macOS that limit is at least 64 MiB, or 1/75 of the free memory
        where that is less. run makes a temporary directory under $TMPDIR
        (else $TMP, $TEMP, /tmp) per run. run uses the VM's production executor, which keeps no trace,
        so its answer does not grow with the number of steps. Its limits:
        --fuel, and memory. A run may take 7/8 of the memory that is free when
        it starts, or the <MiB> that --memory gives, at least 32, or what
        `ulimit -v` or `ulimit -d` allows if that is less
        (`firth` itself needs 4.5 GiB of either). One that needs more, such as
        an endless recursion, exits 70 and says so. This is so for one run at a time: several at once
        can use up the machine, so give each --memory. So can one whose --memory is
        above what is free. Where nobody watches, give --fuel: a run that
        it stops writes out what the program wrote, and an interrupt loses up to
        64 KiB of it. On macOS a
        run may pass its limit by about 5 %, and by more in one case (see
        docs/getting-started.md). Where
        nothing says how much is free, a run stops at 2^20
        frames or 2^22 stack values instead. At --fuel and at those two the
        stack before the step that would pass the limit is shown. The VM refuses a body over 4096
        instructions and more than 4096 words; --stack holds at most 4096
        values (more is refused with 64).

test    Runs every case in a case file (format firth.cases.v1; see
        docs/getting-started.md). The case file names its source files. Each
        case that runs is executed on the VM's production executor, which run
        uses, and on the reference interpreter, which must agree, and the
        result is compared with the case's expected stack, fault or refusal,
        or for a program with everything it wrote, the files, the input it
        left and its exit status. A case gives a program its input, arguments
        and files (`world`); no real file or stream is touched. A long
        input or content is kept in a file beside the case file and given as
        {\"file\": \"<path>\"}. Given
        <name>.firth, the case file <name>.cases.json beside it is read.
        Results go to stdout, one line per case. A case's `fuel` (from 0 to
        1000000000) is its step budget, and its stack holds at most 4096
        values.
        The VM's conformance executor and the Lean target semantics run each
        case too, and must agree as well (67). They stop at 256 calls inside
        one another that are not tail calls, and at 1000000 steps. A case that
        only they stopped in that way passes on the other two alone; its line
        and the last line say so.
        The VM has no time limit here, and no limit of frames or of its stack:
        a case ends by its `fuel` or when the memory of the machine is used
        up. A case whose files need more memory than is free is a tool failure
        (69) and does not run.
        --trace also compares the charge and the stack at each of the first
        4096 steps, between the reference interpreter and the conformance
        executor only; the stacks not where one of them holds a quotation
        (`unsupported-quotation-values`). A case that passed a
        limit above then fails (66), and one whose answer, with the stack and
        frames at each step, is larger than 64 MiB is a tool failure (69).

Options:
  --root <dir>   source root that imports resolve under (default: the
                 directory of the source file, or for test the case file's
                 `root`)
  --stdlib <dir> the standard library, whose files a program imports as
                 `std:<file>.firth` (default: the one that came with this
                 command: lib/firth/stdlib beside its bin directory, or in the
                 checkout it was built in, stdlib)
  --vm <path>    the firth-vm binary; else $FIRTH_VM; else the one beside this
                 command, or in the checkout it was built in, the release build,
                 then the debug build, under src/runtime/vm

Exit status:
  0   accepted; built; the run finished; every case passed
  1 to 63  run: the status the program returned
  64  usage: bad arguments, an unknown entry word, an entry that takes the
      World but is not a program, a starting stack of the wrong form or type, or (test) a malformed case file, when no case runs
  65  the program was refused by the checker or the compiler, or the VM
      refused a built program
  66  test: a case failed (a wrong result, a wrong or missing refusal or
      fault, an invalid case such as an unknown entry or a stack of the wrong
      type for it, or the fuel ran out, which is inconclusive)
  67  test: the executors disagreed on a case
  69  tool failure: a file or case file could not be read, or a built
      program written, there is no
      standard library for a program that imports from it, the VM is missing,
      cannot run programs (an older build), failed, gave an answer or error output
      over its limit, the memory did not suffice for the VM, its answer or
      a case, no temporary directory could be made, an executor's answer was
      malformed, a run the comparison cannot judge, or an internal
      error
  70  run: the program trapped, reached a limit (the --fuel step limit, its
      memory, or, where that is not known, the VM's frames or stack values) or
      returned a status outside 0 to 63
  74  run: a host error: standard input, output or error failed under a
      program
  141 a write to standard output failed because it was closed (for example,
      piped into `head`). A command that writes nothing there, such as a run
      that traps, keeps its own status. Writing to a closed standard error is
      ignored and does not change the status
  128+n  run: signal n killed the VM under a program
For test, when several apply the highest of 69, 67 and 66 is returned.
"

/-! ## Arguments -/

structure Options where
  positional : List String := []
  root : Option String := none
  stdlib : Option String := none
  entry : Option String := none
  stack : Option String := none
  fuel : Option String := none
  memory : Option String := none
  vm : Option String := none
  output : Option String := none
  json : Bool := false
  trace : Bool := false
  /-- What follows `--`, for the program; `none` without a `--`. -/
  args : Option (List String) := none

private def valued : List String := ["--root", "--stdlib", "--entry", "--stack", "--fuel", "--memory", "--vm", "-o"]

def parseOptions (allowed : List String) : List String → Options → Except String Options
  | [], options => pure { options with positional := options.positional.reverse }
  | "--" :: rest, options =>
      if allowed.contains "--" then
        pure { options with positional := options.positional.reverse, args := some rest }
      else .error "unknown option --"
  | "--trace" :: rest, options =>
      if options.trace then .error "--trace is given twice"
      else if allowed.contains "--trace" then parseOptions allowed rest { options with trace := true }
      else .error "unknown option --trace"
  | "--json" :: rest, options =>
      if options.json then .error "--json is given twice"
      else if allowed.contains "--json" then parseOptions allowed rest { options with json := true }
      else .error "unknown option --json"
  | flag :: rest, options =>
      if valued.contains flag then
        if !allowed.contains flag then .error s!"unknown option {flag}" else
        let given := match flag with
          | "--root" => options.root | "--stdlib" => options.stdlib | "--entry" => options.entry | "--stack" => options.stack
          | "--fuel" => options.fuel | "--memory" => options.memory | "-o" => options.output | _ => options.vm
        if given.isSome then .error s!"{flag} is given twice" else
        match rest with
        | value :: rest =>
            if value == "--json" || value == "--trace" || value == "--" || valued.contains value then .error s!"{flag} needs a value" else
            let options := match flag with
              | "--root" => { options with root := some value }
              | "--stdlib" => { options with stdlib := some value }
              | "--entry" => { options with entry := some value }
              | "--stack" => { options with stack := some value }
              | "--fuel" => { options with fuel := some value }
              | "--memory" => { options with memory := some value }
              | "-o" => { options with output := some value }
              | _ => { options with vm := some value }
            parseOptions allowed rest options
        | [] => .error s!"{flag} needs a value"
      else if flag.startsWith "-" && flag != "-" then .error s!"unknown option {flag}"
      else parseOptions allowed rest { options with positional := flag :: options.positional }

/-- An error that ends the command with a given exit status. -/
structure Stop where
  status : UInt32
  message : String

abbrev CliM := ExceptT Stop IO

private def stop (status : UInt32) (message : String) : CliM α := throw { status, message }

/-- Prints on standard output. If it cannot be written (the reader
has gone, or the stream is closed), the command ends with 141. -/
def sayWith (print : IO.FS.Stream → IO Unit) : CliM Unit := do
  let write : IO Unit := do let out ← IO.getStdout; print out; out.flush
  match ← write.toBaseIO with
  | .ok () => pure ()
  | .error _ => throw { status := exitStdoutClosed, message := "standard output was closed" }

/-- Prints a line on standard output, as `sayWith` does. -/
def say (line : String) : CliM Unit := sayWith (·.putStrLn line)

/-- Prints on standard error, best effort: a failure to write is
ignored, and the command's own status stands. -/
def warnWith (print : IO.FS.Stream → IO Unit) : IO Unit := do
  try (do let err ← IO.getStderr; print err; err.flush) catch _ => pure ()

/-- Prints a line on standard error, as `warnWith` does. -/
def warn (line : String) : IO Unit := warnWith (·.putStrLn line)

/-- Runs an `IO` step, reporting any error it throws as a tool failure. -/
def tool (action : IO α) : CliM α := do
  match ← (action.toBaseIO) with
  | .ok value => pure value
  | .error error => stop exitToolFailure (toString error)

/-- The step limit `--fuel` gives, or `unlimited`. -/
def parseFuel (text : Option String) : CliM Nat :=
  match text with
  | none => pure unlimited
  | some text => match (if !text.isEmpty && text.toList.all Char.isDigit then text.toNat? else none) with
    | some n => if n ≤ unlimited then pure n else
        stop exitUsage s!"--fuel: expected an integer from 0 to {unlimited}"
    | none => stop exitUsage s!"--fuel: expected an integer from 0 to {unlimited}"

/-- The MiB that `--memory` gives. The VM takes what is given, whatever is free. -/
def parseMemory (text : Option String) : CliM (Option Nat) := do
  let some text := text | return none
  let wrong := s!"--memory: expected an integer from {Pipeline.leastMemory} to {unlimited}, a number of MiB"
  if text.isEmpty || !text.toList.all Char.isDigit then stop exitUsage wrong
  match text.toNat? with
  | some mib => if Pipeline.leastMemory ≤ mib && mib ≤ unlimited then pure (some mib) else stop exitUsage wrong
  | none => stop exitUsage wrong

/-! ## Finding the VM -/

/-- How to get the `firth-vm` that fits this `firth`, as a sentence for a message. -/
def fittingVm : IO String := do
  match ← home with
  | .installed top =>
      pure s!"Use the one that came with this firth, {top / "bin" / "firth-vm"}: leave out --vm and unset FIRTH_VM"
  | .checkout root =>
      let vmDir := root / "src" / "runtime" / "vm"
      pure (if ← vmDir.isDir then s!"Build it with `(cd {vmDir} && cargo build --release --locked)`"
        else "Build it with `cargo build --release --locked` in the checkout's src/runtime/vm")

/-- The `firth-vm` to run: `--vm`, else `FIRTH_VM`, else the one beside an
installed `firth`, or in a checkout the release build, else the debug build.
Never builds anything. A relative path
is made absolute against the current directory, so the file checked here is
the one run (the shell would search `PATH` for a bare name). -/
def findVm (explicit : Option String) : IO String := do
  let named ← match explicit with
    | some path => pure (some (path, "--vm"))
    | none => pure ((← IO.getEnv "FIRTH_VM").map (·, "FIRTH_VM"))
  if let some (path, origin) := named then
    if (← System.FilePath.pathExists path) && !(← System.FilePath.isDir path) then
      let file : System.FilePath := path
      let cwd ← IO.currentDir
      return (if file.isAbsolute then file else cwd / file).toString
    throw <| IO.userError s!"{origin} names {path}, which is not a file"
  match ← home with
  | .checkout root =>
      for profile in ["release", "debug"] do
        let candidate := root / "src" / "runtime" / "vm" / "target" / profile / "firth-vm"
        if ← candidate.pathExists then return candidate.toString
      throw <| IO.userError s!"no firth-vm found. {← fittingVm}, or name one with --vm or FIRTH_VM"
  | .installed top =>
      let beside := top / "bin" / "firth-vm"
      if (← beside.pathExists) && !(← beside.isDir) then return beside.toString
      throw <| IO.userError s!"no firth-vm found: there is none at {beside}, where the one that came with this firth should be. Put it back there, or name one with --vm or FIRTH_VM"

/-- What an installed `firth` says it was built from: the line that
`tools/release/make_archive.py` wrote. A checkout has none, since what was built
there can be older or newer than its commit. -/
def builtFrom : IO (Option String) := do
  let .ok (.installed top) ← home.toBaseIO | return none
  match ← (IO.FS.readFile (Home.libraryDir top / "commit")).toBaseIO with
  | .ok text => pure (some text.trimAscii.toString)
  | .error _ => pure none

/-! ## Printing values -/

/-- Writes `out` and then the plain JSON of each value of a stack, as `--stack` takes it,
in pieces (`writeJson`), and gives the last piece, which is not written. A quotation is
shown as a marker, since it has no plain form. -/
def writeStack {m : Type → Type} [Monad m] (write : String → m Unit) (out : String) (stack : Json) : m String := do
  let mut out := out ++ "["
  let mut first := true
  for value in (asArray? stack).getD [] do
    if !first then out := out ++ ", "
    first := false
    -- `writeJson` does this for a value, but a marker of a quotation is none.
    if out.utf8ByteSize ≥ 65536 then
      write out
      out := ""
    match member value "literal" with
    | some literal => out ← writeJson write out ((member literal "value").getD .null)
    | none => out := out ++ (if member value "kind" == some (.str "world") then "\"<world>\"" else "\"<quotation>\"")
  return out ++ "]"

/-- What `writeStack` writes, as one text: for `firth test`. -/
def plainStack (stack : Json) : String :=
  let (last, text) := (writeStack (m := StateM String) (fun piece => modify (· ++ piece)) "" stack).run ""
  text ++ last

/-- Prints a line on standard output that ends with a stack, which is not held as a whole
in its printed form. What can be wrong with the stack is to be found before: once a part of
it is written, the only other end is that of `say`. -/
def sayStack (stack : Json) : CliM Unit := sayWith fun out => do
  out.putStrLn (← writeStack out.putStr "" stack)

/-- The same on standard error, after `start`, with the rule of `warn`. -/
def warnStack (start : String) (stack : Json) : IO Unit := warnWith fun err => do
  err.putStrLn (← writeStack err.putStr start stack)

/-- An error without its middle if it is very long, as it is when a part of a malformed
answer is in it: before it is gone through for names, which makes copies of it. -/
def shortened (error : String) : String :=
  if error.utf8ByteSize ≤ 4000 then error
  else s!"{error.take 2000} ... {error.takeEnd 2000}"

/-! ## check -/

private def fileOfWord (elaboration : Json) (word : String) : Option String :=
  (declaredWord elaboration word).map (·.path)

private def diagnostics (elaboration : Json) : List Json :=
  ((member elaboration "diagnostics").bind asArray?).getD []

private def warnings (elaboration : Json) : List Json :=
  ((member elaboration "warnings").bind asArray?).getD []

/-- The warnings a person is shown, and how many each imported file has, in the
files' load order: the root file's are its author's to act on, and those of
the files it imports are counted. -/
private def warningsByFile (loaded : Loaded) (elaboration : Json) : List Json × List (String × Nat) :=
  let pathOf (item : Json) : String := ((member item "source_path").bind asStr?).getD loaded.main.path
  let (own, imported) := (warnings elaboration).partition (pathOf · == loaded.main.path)
  (own, (imported.map pathOf).eraseDups.map fun path =>
    (path, (imported.filter (pathOf · == path)).length))

/-- The warnings as text: those of the root file in full, and one line for
those of imported files. -/
private def warningTexts (loaded : Loaded) (elaboration : Json) : List String :=
  let (own, imported) := warningsByFile loaded elaboration
  let total := (imported.map (·.2)).foldl (· + ·) 0
  own.map (Render.warning loaded.display loaded.text?) ++
    match imported with
    | [] => []
    | [(path, _)] =>
        [s!"{Render.count total "warning"} in an imported file, {loaded.display path}; to see {if total == 1 then "it" else "them"}: {loaded.checkCommand path}"]
    | (path, _) :: _ =>
        let files := ", ".intercalate (imported.map fun (path, count) => s!"{loaded.display path} ({count})")
        [s!"{total} warnings in imported files: {files}; to see a file's, check it: {loaded.checkCommand path}"]

/-- The rendered refusal of a program: every diagnostic, then a summary. -/
def refusalText (loaded : Loaded) (elaboration : Json) (compiled : Option Json) : String :=
  let display := loaded.display
  let text? := loaded.text?
  let parts := match compiled with
    | none => (diagnostics elaboration).map (Render.diagnostic display text?)
    | some compiled =>
        warningTexts loaded elaboration ++
          [Render.compileError display (fileOfWord elaboration)
            ((member compiled "compile_error").getD .null) (shown elaboration)]
  let errors := match compiled with
    | none => (diagnostics elaboration).filter fun envelope =>
        ((member envelope "body").bind (member · "severity")) != some (Json.str "warning")
    | some _ => [Json.null]
  "\n\n".intercalate parts ++ s!"\n\n{display loaded.main.path}: refused ({Render.count errors.length "error"})"

/-- A word as a person reads it: with its file when its name alone is
another's. -/
private def shownWord (elaboration : Json) (word : String) : String :=
  let name := shown elaboration word
  if name == word && (named elaboration word).map (·.key) != some word then
    s!"{name}@{(fileOfWord elaboration word).getD "?"}" else name

/-- `json` with every string in it as a person reads it (`shown`). -/
private partial def shownStrings (elaboration : Json) : Json → Json
  | .str text => .str (shown elaboration text)
  | .arr items => .arr (items.map (shownStrings elaboration))
  | .obj members => Json.mkObj (members.toList.map fun (key, value) => (key, shownStrings elaboration value))
  | json => json

/-- Stops a command that takes source when it is given a built program. -/
private def needSource (file command : String) : CliM Unit := do
  if ← isProgramFile file then
    stop exitUsage s!"{file} is a built program, and {command} takes its source; run it with `firth run`"

/-- `firth check`. -/
def check (options : Options) : CliM UInt32 := do
  let [file] := options.positional | stop exitUsage "check takes one source file"
  needSource file "check"
  let loaded ← tool (load file options.root options.stdlib)
  let elaboration ← tool (elaborate loaded "check")
  if member elaboration "status" == some (.str "failure") then
    say (if options.json then elaboration.compress else refusalText loaded elaboration none)
    return exitRefused
  let (words, generic) := sourceWords elaboration
  let shownWord := shownWord elaboration
  -- A generic word is checked for every type, and compiled at each type a
  -- word of the program uses it at. A library of generic words alone leaves
  -- nothing to compile.
  if let some entry := (wordNames elaboration).head? then
    let compiled ← tool (compile loaded elaboration entry "check")
    if member compiled "status" == some (.str "failure") then
      say (if options.json then (shownStrings elaboration compiled).compress else refusalText loaded elaboration (some compiled))
      return exitRefused
  if options.json then
    say (Json.mkObj [("status", .str "success"), ("command", .str "check"),
      ("words", .arr ((words ++ generic).map fun word => Json.str (shownWord word)).toArray),
      ("warnings", .arr ((warnings elaboration).map fun warning =>
        match (member warning "word").bind asStr? with
        | some word => warning.setObjVal! "word" (.str (shownWord word))
        | none => warning).toArray)]).compress
  else
    for text in warningTexts loaded elaboration do
      say (text ++ "\n")
    let (own, imported) := warningsByFile loaded elaboration
    let warned := Render.count own.length "warning" ++
      (if imported.isEmpty then "" else s!", {(imported.map (·.2)).foldl (· + ·) 0} in imported files")
    let compiled := if words.isEmpty && generic.isEmpty then "types checked, no words"
      else s!"{Render.count words.length "word"} checked and compiled"
    let instances := (wordNames elaboration).length - words.length
    let checked := if generic.isEmpty then compiled
      else s!"{if words.isEmpty then "" else compiled ++ ", "}{Render.count generic.length "generic word"} checked{if instances == 0 then "" else s!" and compiled as {Render.count instances "instance"}"}"
    say s!"{loaded.display loaded.main.path}: ok ({checked}, {warned})"
  return exitOk

/-! ## run -/

/-- Parses `--stack` as JSON, refusing what `Json.parse` alone would let
through: a number with a fraction or an exponent, a duplicate member, and a
string with a lone surrogate escape, which names no bytes (Lean's reader would
turn it into U+FFFD). -/
def parseStack (text : String) : CliM Json := do
  if let .error error := integerNumbersOnly text.toUTF8 then stop exitUsage s!"--stack: {error}"
  match Firth.Agent.rejectDuplicateMembers text with
  | .ok () => pure ()
  | .error .duplicate => stop exitUsage "--stack: a JSON object has a duplicate member"
  | .error .malformed => stop exitUsage "--stack: not JSON, or a string holds a lone surrogate escape"
  match Json.parse text with
  | .ok json => pure json
  | .error error => stop exitUsage s!"--stack: not JSON ({error})"

/-- Parses `--stack` and checks it against the entry's declared inputs.
`entry` is its name in the dictionary (`named`). -/
def startingStack (elaboration : Json) (entry : String) (text : String) : CliM (List Json) := do
  let json ← parseStack text
  if let .error error := checkValues json then stop exitUsage s!"--stack: {error}"
  match startingValues elaboration entry json with
  | .ok values => pure values
  -- A value of the wrong form, as `checkValues` reports one.
  | .error error => stop exitUsage (shown elaboration (if error.startsWith "initial stack: " then s!"--stack: {error}" else error))

/-- The words a person may name as the entry, as they name them: the root
file's, and those another file exports. -/
private def entryNames (elaboration : Json) (words : List String) : List String :=
  words.filterMap fun word =>
    let name := Firth.Elaborator.writtenName word
    if (named elaboration name).any fun found => found.key == word && found.kind == "word" then some name else none

/-- The dictionary's name for the entry a person names, or why it is none. -/
private def entryWord (elaboration : Json) (entry : String) : Except String String :=
  let (words, generic) := sourceWords elaboration
  match named elaboration entry with
  | some found => match found.kind with
    | "word" => pure found.key
    | "generic" =>
      .error s!"`{entry}` is generic: it is compiled for the types a word calls it with, so it cannot be the entry itself. Name a word that calls it, as in `: main ( -- ) ... {entry} ... ;`"
    | "operation" =>
      .error s!"`{entry}` is an operation that a type generates: it is compiled where a word calls it, so it cannot be the entry itself. Name a word that calls it, as in `: main ( -- ) ... {entry} ... ;`"
    | kind =>
      .error s!"`{entry}` is a {kind}, a type and not a word, so it cannot be the entry. Name a word that uses it"
  | none =>
  if words.isEmpty && generic.isEmpty then
    .error s!"unknown entry word `{entry}`; the program declares types and no words"
  else if let some file := keptIn elaboration entry then
    .error s!"`{entry}` is a word of `{file}`, which does not export it, so no other file can name it and it is no entry of this program; export it there, or run that file by itself"
  else if words.isEmpty then
    .error s!"unknown entry word `{entry}`; every word the program defines is generic, and one is compiled only where another word calls it"
  else .error s!"unknown entry word `{entry}`; the program defines {", ".intercalate ((entryNames elaboration words).map (s!"`{·}`"))}"

/-- The word a program starts at, by its name in the dictionary: `--entry`, or
else `main`, as the root file writes them. -/
private def chooseEntry (options : Options) (elaboration : Json) (command : String) : CliM String := do
  match options.entry with
  | some entry =>
      match entryWord elaboration entry with
      | .error error => stop exitUsage error
      | .ok word => pure word
  | none =>
      let words := wordNames elaboration
      let main := named elaboration "main"
      let some word := main.bind fun found => if found.kind == "word" then some found.key else none
        | stop exitUsage s!"{command} needs --entry <word>: the program has no `main`{if main.isSome then " that can be the entry" else ""}; it defines {", ".intercalate ((entryNames elaboration words).map (s!"`{·}`"))}"
      if !takesWorld elaboration word then
        stop exitUsage s!"{command} needs --entry <word>: `main` is {if command == "run" then "run" else "built"} without it only when it is a program, which takes the World"
      pure word

/-- `firth build`. -/
def build (options : Options) : CliM UInt32 := do
  let [file] := options.positional | stop exitUsage "build takes one source file"
  needSource file "build"
  let output := options.output.getD
    ((if file.endsWith ".firth" then (file.dropEnd ".firth".length).toString else file) ++ ".image")
  -- Lean reads each byte of a name that is not UTF-8 as this character, so the
  -- file would be another one than was asked for.
  if output.contains '\uFFFD' then
    stop exitUsage s!"the output's name {output} is not UTF-8, or holds U+FFFD, and `firth` cannot write to it; name another file with -o"
  -- Whatever is there and is not a built program may be a source, under this
  -- name or another.
  let found ← tool (outputAt output)
  if found == .other then
    stop exitUsage s!"{output} is there and is not a built program, so build does not replace it; name another file with -o, or remove it"
  let loaded ← tool (load file options.root options.stdlib)
  let elaboration ← tool (elaborate loaded "build")
  if member elaboration "status" == some (.str "failure") then
    warn (refusalText loaded elaboration none)
    return exitRefused
  let entry := options.entry.getD "main"
  let word ← chooseEntry options elaboration "build"
  if !takesWorld elaboration word then
    stop exitUsage s!"`{entry}` is not a program, which takes the World, so it cannot be built; `firth run --entry {entry}` runs it on a stack"
  if let .error error := programType elaboration word then stop exitUsage (shown elaboration error)
  let compiled ← tool (compile loaded elaboration word "build")
  if member compiled "status" == some (.str "failure") then
    warn (refusalText loaded elaboration (some compiled))
    return exitRefused
  let (name, image) ← tool (programImage compiled)
  let bytes := programFile name image
  let replace (path old : System.FilePath) (bytes : ByteArray) : IO String := do
    writeReplacement (← findVm options.vm) (← fittingVm) path old bytes
  match ← (writeProgramFile output found bytes replace).toBaseIO with
  | .ok said => if !said.isEmpty then warn (printableLine s!"firth: {output}: {said}")
  | .error error => stop exitToolFailure s!"cannot write {output}: {error}"
  say (printableLine s!"{output}: built from {loaded.display loaded.main.path} (entry `{entry}`, {bytes.size} bytes)")
  return exitOk

/-- `firth run` on a program file. Its source was checked when it was built. -/
private def runImage (options : Options) (file : String) : CliM UInt32 := do
  for (flag, given) in [("--entry", options.entry), ("--stack", options.stack),
      ("--root", options.root), ("--stdlib", options.stdlib)] do
    if given.isSome then
      stop exitUsage s!"{file} is a built program, so run takes no {flag} with it{if flag == "--entry" then "; its entry was chosen when it was built" else ""}"
  let fuel ← parseFuel options.fuel
  let memory ← parseMemory options.memory
  let args ← match ← argumentBytes (IO.FS.readBinFile "/proc/self/cmdline") (options.args.getD []) with
    | .ok args => pure args
    | .error error => stop exitUsage error
  let vm ← tool (findVm options.vm)
  match ← tool (runBuilt vm file (options.fuel.map fun _ => fuel) memory args (← fittingVm)) with
  | some status => return status
  | none => stop exitRefused s!"{file} was not run: firth-vm ({vm}) refused it"

/-- What `firth test` allows of memory for each byte of an answer. Reading one long text
was measured to take up to 59. An answer of many small values can take more, and so can a
long text under a `ulimit` (`spacePerRunAnswerByte`, `todo.firth-command`). -/
def memoryPerAnswerByte : Nat := 60

/-- The most bytes an executor may answer with under `firth test`. `named` is the size of
the files that the case names, once for each time it names them. A run that leaves the world the
case expects leaves no more than `named` in it, beside what the case file holds itself.
JSON takes at most 6 bytes for each, and the reference shows the world twice. So no
such run is stopped here once `loadFiles` has let its case through. Where a budget
ends a run of the two limited executors, they show no stack. The stack at a fault
is compared, so it does count, and can be larger: it, and what else a run leaves,
may take what `memory` can hold. -/
def largestAnswer (named : Nat) (memory : Option Nat) : Nat :=
  max (vmOutputLimit + 12 * named) ((memory.map (· / memoryPerAnswerByte)).getD 0)

/-- `firth run`. -/
def run (options : Options) : CliM UInt32 := do
  let file ← match options.positional with
    | [file] => pure file
    | [] => stop exitUsage "run needs a source file"
    | _ => stop exitUsage s!"run takes one source file, but was given {options.positional.length}: {" ".intercalate options.positional}"
  if ← isProgramFile file then return ← runImage options file
  let fuel ← parseFuel options.fuel
  let memory ← parseMemory options.memory
  -- The starting stack's form is checked before the program is loaded, so a
  -- malformed one is a usage error whatever the program.
  let early ← parseStack (options.stack.getD "[]")
  if let .error error := checkValues early then
    stop exitUsage s!"--stack: {error}"
  if let .error error := checkStartingCount early "--stack" then stop exitUsage error
  let loaded ← tool (load file options.root options.stdlib)
  let elaboration ← tool (elaborate loaded "run")
  if member elaboration "status" == some (.str "failure") then
    warn (refusalText loaded elaboration none)
    return exitRefused
  -- `entry` is what a person calls the word, and `word` its dictionary name.
  let entry := options.entry.getD "main"
  let word ← chooseEntry options elaboration "run"
  if takesWorld elaboration word then
    if let .error error := programType elaboration word then stop exitUsage (shown elaboration error)
    if options.stack.isSome then
      stop exitUsage s!"`{entry}` takes the World, so it has no --stack; its input is standard input, files and the arguments after `--`"
    let args ← match ← argumentBytes (IO.FS.readBinFile "/proc/self/cmdline") (options.args.getD []) with
      | .ok args => pure args
      | .error error => stop exitUsage error
    let compiled ← tool (compile loaded elaboration word "run")
    if member compiled "status" == some (.str "failure") then
      warn (refusalText loaded elaboration (some compiled))
      return exitRefused
    let vm ← tool (findVm options.vm)
    return ← tool (runProgram vm compiled (options.fuel.map fun _ => fuel) memory args (← fittingVm))
  if options.args.isSome then
    stop exitUsage s!"arguments after `--` are for a program, which takes the World; `{entry}` does not, and takes its input from --stack"
  let stack ← startingStack elaboration word (options.stack.getD "[]")
  let compiled ← tool (compile loaded elaboration word "run")
  if member compiled "status" == some (.str "failure") then
    warn (refusalText loaded elaboration (some compiled))
    return exitRefused
  -- The VM is looked for only once the program and the inputs are known to
  -- be good, so a usage error is reported as one even with no VM.
  let vm ← tool (findVm options.vm)
  -- The production executor: no trace, so the answer's size does not grow with
  -- the number of steps. `--fuel` is its step limit.
  -- Its memory is its other limit. Only where neither the system nor the VM says how much
  -- there is do the VM's own limits of frames and stack values stay.
  let { limit, measured } ← tool (wordMemory vm memory)
  let request := vmProductionRequest compiled stack fuel "run" (depth := limit.map fun _ => unlimited)
  let most ← tool (answerLimit vm)
  let observation ← tool (runVm vm request "run"
    (outputLimit := most) (memory := limit.map (·.1)) (memoryEnds := true)
    (measured := measured))
  tool (expectProduction observation)
  let decls ← tool (IO.ofExcept (declaredTypes elaboration))
  let finalStack := (member observation "stack").getD (.arr #[])
  if let .error error := validatePureWorld (Json.mkObj [("states", .arr #[])])
      ((member observation "world_observation").getD .null) s!"`{entry}`" then
    stop exitToolFailure s!"firth-vm: {error}"
  -- Each value is checked as a portable value, a quotation apart, which is shown as a marker.
  let checkBesideQuotations (label : String) : CliM Unit := do
    for (value, index) in ((asArray? finalStack).getD []).zipIdx do
      if !isQuotation value then
        if let .error error := validatePortableStack (.arr #[value]) label (decls := decls) then
          stop exitToolFailure (shown elaboration <| (shortened error).replace "stack[0]" s!"stack[{index}]")
  match member observation "status" with
  | some (.str "success") =>
      if holdsQuotation finalStack then
        checkBesideQuotations "firth-vm"
        -- As `statusOf` prints a message.
        warnStack s!"firth: {printableLine s!"`{entry}` finished, but its final stack holds a quotation, which has no JSON form: "}" finalStack
        return exitToolFailure
      if let .error error := validatePortableStack finalStack "firth-vm" (decls := decls) then
        stop exitToolFailure (shown elaboration (shortened error))
      sayStack finalStack
      return exitOk
  | status =>
      if member observation "trap_subcode" == some (.str "allocation-failure") then
        let place := match (member observation "location").bind (fun at' => do
            pure (← (← member at' "word") |> asStr?, ← (← member at' "pc") |> asInt?)) with
          | some (word, pc) => s!" at {shownWord elaboration word}@{pc}"
          | none => ""
        let named := options.vm.isSome || (← IO.getEnv "FIRTH_VM").isSome
        warn s!"{loaded.display loaded.main.path}: `{entry}` reached its memory limit{place}: {memoryLimitText named limit memory}"
        return exitTrapped
      -- `expectProduction` has checked the fault name or the limit.
      let stopped := if status == some (.str "limit") then "firth-vm limit" else "firth-vm trap"
      checkBesideQuotations stopped
      let trap := ((member observation "trap").bind asStr?).getD "?"
      let subcode := match (member observation "trap_subcode").bind asStr? with
        | some code => if code.isEmpty then "" else s!" ({code})"
        | none => ""
      if status == some (.str "limit") then
        let limit := ((member observation "limit").bind asStr?).getD "?"
        let what := match limit with
          | "step-limit" => s!"reached the limit of {fuel} steps that --fuel gave"
          | "frame-limit" => "reached the VM's frame budget (frame-limit)"
          | _ => "reached the VM's value-stack budget (stack-limit)"
        warnStack s!"{loaded.display loaded.main.path}: `{entry}` {what}\n  stack before the step that would pass it, bottom to top: " finalStack
      else
        warnStack s!"{loaded.display loaded.main.path}: `{entry}` trapped with {trap}{subcode}\n  stack at the trap, bottom to top: " finalStack
      return exitTrapped

/-! ## test -/

/-- How one case ended. -/
inductive Outcome where
  /-- `limited`: only the reference and the production executor finished. -/
  | passed (detail : String) (limited : Bool := false)
  | failed (reason : String)
  | disagreed (reason : String) (production vm target reference : Json)
  | toolFailure (reason : String)

/-- One executor's result in a line. -/
def describe (observation : Json) : String :=
  let status := ((member observation "status").bind asStr?).getD "?"
  let trap := match (member observation "trap").bind asStr? with
    | some trap => s!" {trap}" ++ (match (member observation "trap_subcode").bind asStr? with
        | some code => if code.isEmpty then "" else s!" ({code})"
        | none => "")
    | none => ""
  let cost := (member observation "cost").getD .null
  let trap := match (member observation "limit").bind asStr? with
    | some limit => s!" {limit}"
    | none => trap
  let costs := ["total", "kernel"].filterMap fun key =>
    ((member cost key).bind asInt?).map (s!"{key} {·}")
  let stack := match (member observation "stack").getD (.arr #[]) with
    | .null => "not shown"
    | stack => plainStack stack
  s!"{status}{trap}, stack {stack}, cost {", ".intercalate costs}"

/-- The exit status on a program's final stack: 0 when there is only the
`World`, and the `Int` above it otherwise. No other stack is a program's, so
none has a status (`none`). -/
def programStatus (stack : Json) : Option Int := do
  let isWorld (value : Json) : Bool := member value "kind" == some (.str "world")
  match ← asArray? stack with
  | [world] => if isWorld world then some 0 else none
  | [world, status] =>
      if !isWorld world || member status "kind" != some (.str "literal") then none else
      let literal ← member status "literal"
      if member literal "type" != some (.str "int") then none else
      (← member literal "value") |> asInt?
  | _ => none

/-- How the state a program left differs from the expected one, or `none`.
The unread input is named as the case file names it. -/
private def stateFailure (all : String) (expected : Firth.World.State) (observed : Json) : Option String :=
  (worldDifference (Firth.Agent.worldJson expected) observed).map fun (key, l, r) =>
    s!"wrong {if key == "stdin" then "stdin_rest" else key}: expected {shortly l}, {all} left {shortly r}"

/-- What a program wrote before a fault, for a case that states the fault and
no `expect_world`: shown, since nothing checks it. -/
private def uncheckedWrites (case : Cases.Case) (observed : Json) : String :=
  match case.world with
  | none => ""
  | some start =>
      let before := Firth.Agent.worldJson start
      let written := ["stdout", "stderr", "files"].filterMap fun key =>
        let left := (member observed key).getD .null
        if left == (member before key).getD .null then none else some s!"{key} {shortly left}"
      if written.isEmpty then "" else
        s!"; it left {", ".intercalate written}, which the case does not check (it has no expect_world)"

/-- The executors' results compared with what the case expects. `shown` is how
a person reads a name in a report. -/
def judge (case : Cases.Case) (agreement : Agreement)
    (decls : Interpreter.Decls := []) (shown : String → String := id) : Outcome :=
  let all := if agreement.limit.isSome then "the reference and the production executor" else "every executor"
  let trace := (agreement.traceComparison.map (s!", trace {·}")).getD ""
  let stopped := (agreement.limit.map fun limit =>
    s!" (reference and production executor agree; conformance executor and target semantics stopped at their limit of {limit.show})").getD ""
  let costs := s!"(kernel cost {agreement.kernelCost}{trace}){stopped}"
  match case.expect, agreement.trap with
  | .stack expected, none =>
      let observed := (asArray? agreement.stack).getD []
      match initialValues expected (literalTypes decls observed) (decls := decls) with
      | .error error => .failed s!"the expected stack is not a portable stack: {shown error}"
      | .ok typed =>
          if typed == observed then .passed s!"{plainStack agreement.stack} {costs}"
          else .failed s!"wrong result: expected {expected.compress}, {all} gave {plainStack agreement.stack}"
  | .stack expected, some trap =>
      .failed s!"wrong result: expected {expected.compress}, {all} trapped with {trap}"
  | .trap expected, some trap =>
      if trap == expected then .passed s!"{all} trapped with {trap}{uncheckedWrites case agreement.world}{stopped}"
      else .failed s!"wrong result: expected the fault {expected}, {all} trapped with {trap}"
  | .trap expected, none =>
      .failed s!"wrong result: expected the fault {expected}, {all} finished with {plainStack agreement.stack}"
  | .refusal code, _ => .failed s!"expected a refusal with {code}, but the program was accepted and ran"
  | .world expected status, none =>
      match programStatus agreement.stack, stateFailure all expected agreement.world with
      | none, _ => .toolFailure s!"{all} finished the program with a stack that is not a program's: {agreement.stack.compress}"
      | _, some reason => .failed reason
      | some observed, none =>
          if observed != status then
            .failed s!"wrong exit status: expected {status}, {all} returned {observed}"
          else .passed s!"stdout {shortly ((member agreement.world "stdout").getD .null)}, status {status} {costs}"
  | .world .., some trap =>
      .failed s!"wrong result: expected the program to finish, {all} trapped with {trap}"
  | .trapWorld code expected, some trap =>
      if trap != code then
        .failed s!"wrong result: expected the fault {code}, {all} trapped with {trap}"
      else match stateFailure all expected agreement.world with
        | some reason => .failed reason
        | none => .passed s!"{all} trapped with {trap}, stdout {shortly ((member agreement.world "stdout").getD .null)}{stopped}"
  | .trapWorld code _, none =>
      .failed s!"wrong result: expected the fault {code}, {all} finished with {plainStack agreement.stack}"

/-- The diagnostic codes of a refusal. -/
def refusalCodes (elaboration : Json) (compiled : Option Json) : List String :=
  match compiled with
  | some compiled => (((member compiled "compile_error").bind (member · "code")).bind asStr?).toList
  | none => (diagnostics elaboration).filterMap fun envelope =>
      ((member envelope "body").bind (member · "code")).bind asStr?

/-- Caches, so each source is loaded and checked once and each entry compiled
once, as the same text. -/
structure Cache where
  loaded : List (String × Loaded) := []
  elaborated : List (String × Json) := []
  compiled : List ((String × String) × Json) := []

/-- The most memory, in bytes, that judging a case was measured to take for each
byte of a file it names (`docs/getting-started.md`), times each time it names it:
in a file that is UTF-8, and in another, whose bytes the executors exchange as
numbers. -/
def memoryPerByte (utf8 : Bool) : Nat := if utf8 then 130 else 200

/-- Reads the files a case names, unless `memory` may not suffice to judge a case
with files of that size: the need is an estimate from the costliest contents
measured. A file too large for that is not read. Gives the size of the files too,
once for each time the case names them. -/
def loadFiles (case : Cases.Case) (memory : Option Nat) : IO (Except String (Cases.Case × Nat)) := do
  let mut read : List (String × ByteArray) := []
  let mut size := 0
  let mut need := 0
  for path in case.fileNames do
    let bytes ← match read.lookup path with
      | some bytes => pure (some bytes)
      | none =>
          match ← (System.FilePath.metadata path).toBaseIO with
          | .error error => return .error s!"cannot read {path}: {error}"
          | .ok info =>
              if info.type != .file then return .error s!"cannot read {path}: it is not a regular file"
              if memory.any (· < need + info.byteSize.toNat * memoryPerByte true) then
                size := size + info.byteSize.toNat
                need := need + info.byteSize.toNat * memoryPerByte true
                pure none
              else match ← (IO.FS.readBinFile path).toBaseIO with
              | .error error => return .error s!"cannot read {path}: {error}"
              | .ok bytes => pure (some bytes)
    if let some bytes := bytes then
      read := (path, bytes) :: read
      size := size + bytes.size
      need := need + bytes.size * memoryPerByte (bytes.validateUTF8)
    if let some memory := memory then
      if memory < need then
        return .error s!"the case names files of {size} bytes or more, and judging it may take up to {mebibytes need} of memory, where {mebibytes memory} is free or allowed; nothing was run"
  let case ← case.withFiles fun path => pure ((read.lookup path).getD .empty)
  pure (.ok (case, size))

/-- Runs the four executors on one case that compiled, and judges it. With
`trace`, the reference interpreter and the conformance executor are compared
step by step too. `word` is the
dictionary's name for the case's entry. -/
def runExecutors (vm : String) (trace : Bool) (compiled elaboration : Json) (word : String) (case : Cases.Case) : IO Outcome := do
  let invalid : Option String := match case.world, takesWorld elaboration word with
    | some _, false => some s!"`{case.entry}` does not take the World, so the case needs a `stack`, not a `world`"
    | none, true => some s!"`{case.entry}` takes the World, so the case needs a `world`, not a `stack`"
    | none, false => none
    | some _, true => match programType elaboration word with
      | .ok _ => none
      | .error error => some (shown elaboration error)
  if let some error := invalid then return .failed s!"invalid case: {error}"
  let stack ← if case.world.isSome then pure [] else
    match startingValues elaboration word case.stack with
    | .ok stack => pure stack
    | .error error => return .failed s!"invalid case: {shown elaboration error}"
  let memory ← remainingMemory
  let (case, named) ← match ← loadFiles case memory with
    | .ok loaded => pure loaded
    | .error error => return .toolFailure error
  -- A trace keeps the fixed limit, which the VM has for it too.
  let largest := if trace then vmOutputLimit else largestAnswer named memory
  let answer (run : IO Json) : IO Json := try run catch error =>
    let text := toString error
    throw <| IO.userError (if !trace && (text.splitOn s!"larger than {largest} bytes").length > 1 then
      s!"{text}; that is the most an answer to this case may have, from the size of its files and the memory that is free"
      else text)
  let decls ← IO.ofExcept (declaredTypes elaboration)
  let world := case.world.map Firth.Agent.worldJson
  -- The conformance executor and the target semantics take no larger budget.
  let request := vmRequest compiled stack (min case.fuel maxFuel) "case" world trace
  -- The case's `fuel` bounds every run here, and the reference has no other
  -- limit, so the VM has no deadline and no limit of frames or of the stack.
  let onVm (request : String) : IO Json := answer (runVm vm request "case" none largest)
  let production ← onVm (vmProductionRequest compiled stack case.fuel "case" world (some unlimited))
  expectProductionRun production world.isSome decls
  let vmObservation ← onVm request
  expectRun "vm-run" vmObservation world.isSome decls trace
  let target ← answer (runTarget request "case" largest)
  expectRun "target-run" target world.isSome decls trace
  let reference ← answer (runReference elaboration word stack case.fuel "case" world decls trace largest)
  expectRun "reference-run" reference world.isSome decls trace
  let outcome (verdict : Verdict) (judged : Agreement → Outcome) : Outcome := match verdict with
    -- What the executors answered names a type as the dictionary does.
    | .unsupported reason => .toolFailure (shown elaboration reason)
    | .disagreed reason => .disagreed (shown elaboration reason) production vmObservation target reference
    | .exhausted reason => .failed reason
    | .agreed agreement => judged agreement
  return outcome (decide vmObservation target production reference case.name case.fuel world.isSome decls)
    fun agreement =>
      if !trace then match judge case agreement decls (shown elaboration) with
        | .passed detail _ => .passed detail agreement.limit.isSome
        | outcome => outcome
      else match agreement.limit with
        | some limit => .failed s!"--trace compares every step, and the conformance executor and the target semantics stopped at their limit of {limit.show}; without --trace the reference and the production executor judge this case"
        | none => outcome (classify vmObservation target reference case.name (min case.fuel maxFuel) world.isSome decls)
            fun agreement => judge case agreement decls (shown elaboration)

/-- Runs a step, an exception of it becoming its message. -/
private def attempt {α : Type} (step : IO α) : StateT Cache IO (Except String α) := do
  match ← (step.toBaseIO : IO (Except IO.Error α)) with
  | .ok value => pure (.ok value)
  | .error error => pure (.error (toString error))

/-- Runs one case on the four executors. -/
def runCase (vm root : String) (stdlib : Option String) (trace : Bool) (case : Cases.Case) : StateT Cache IO Outcome := do
  let cache ← get
  -- A step that throws is a tool failure of this case. The steps before it
  -- that succeeded stay cached, so a later case runs the same text of the
  -- source; the step that threw is not cached.
  let loaded ← match cache.loaded.lookup case.source with
    | some loaded => pure loaded
    | none =>
        match ← attempt (load case.source (some root) stdlib) with
        | .error error => return .toolFailure error
        | .ok loaded =>
            modify fun c => { c with loaded := c.loaded ++ [(case.source, loaded)] }
            pure loaded
  let elaboration ← match (← get).elaborated.lookup case.source with
    | some json => pure json
    | none =>
        match ← attempt (elaborate loaded "case") with
        | .error error => return .toolFailure error
        | .ok json =>
            modify fun c => { c with elaborated := c.elaborated ++ [(case.source, json)] }
            pure json
  let refused (codes : List String) : Outcome :=
    let shown := ", ".intercalate codes
    match case.expect with
    | .refusal code =>
        if codes.contains code then .passed s!"refused with {code}"
        else .failed s!"wrong refusal: expected {code}, refused with {shown}"
    | _ => .failed s!"the program was refused with {shown}"
  if member elaboration "status" == some (.str "failure") then
    return refused (refusalCodes elaboration none)
  let word ← match entryWord elaboration case.entry with
    | .error error => return .failed s!"invalid case: {error}"
    | .ok word => pure word
  let compiled ← match (← get).compiled.lookup (case.source, case.entry) with
    | some json => pure json
    | none =>
        match ← attempt (compile loaded elaboration word "case") with
        | .error error => return .toolFailure error
        | .ok json =>
            modify fun c => { c with compiled := c.compiled ++ [((case.source, case.entry), json)] }
            pure json
  if member compiled "status" == some (.str "failure") then
    return refused (refusalCodes elaboration (some compiled))
  if let .refusal code := case.expect then
    return .failed s!"expected a refusal with {code}, but the program was accepted"
  match ← attempt (runExecutors vm trace compiled elaboration word case) with
  | .error error => return .toolFailure (shown elaboration error)
  | .ok outcome => return outcome

/-- The case file a `firth test` argument names. -/
def caseFile (argument : String) : String :=
  if argument.endsWith ".firth" then (argument.dropEnd ".firth".length).toString ++ ".cases.json"
  else argument

/-- `firth test`. -/
def test (options : Options) : CliM UInt32 := do
  let [argument] := options.positional | stop exitUsage "test takes one case file"
  let path := caseFile argument
  let convention := "a program's cases are kept in <name>.cases.json beside <name>.firth"
  let looked := if path == argument then path else s!"{path}, the case file of {argument}"
  if !(← System.FilePath.pathExists path) then
    stop exitToolFailure s!"no case file {looked}; {convention}"
  if ← System.FilePath.isDir path then
    stop exitToolFailure s!"{path} is a directory; name a case file, such as <name>.cases.json ({convention})"
  -- Read bounded, so a file far over the limit is refused without being
  -- read whole.
  let bytes ← match ← (readAtMost path (Cases.maxCaseFileBytes + 1)).toBaseIO with
    | .ok bytes => pure bytes
    | .error error => stop exitToolFailure s!"cannot read the case file {path}: {error}"
  if bytes.size > Cases.maxCaseFileBytes then
    stop exitUsage s!"{path}: case file: larger than {Cases.maxCaseFileBytes} bytes; {Cases.tooLargeAdvice}"
  let some text := String.fromUTF8? bytes
    | stop exitToolFailure s!"cannot read the case file {path}: it is not UTF-8"
  let dir := ((System.FilePath.parent path).map (·.toString)).getD "."
  -- A `firth.tests.v1` suite is read as `tools/loop/firth_run.py` reads it:
  -- its path is resolved first, so a symlink to a suite finds the source
  -- beside the suite, and the default root is the resolved source's directory.
  let legacy := match Lean.Json.parse text with
    | .ok json => (member json "schema").bind asStr? == some "firth.tests.v1"
    | .error _ => false
  let dir ← if !legacy then pure dir else
    match ← (IO.FS.realPath path).toBaseIO with
    | .ok real => pure (((System.FilePath.parent real).map (·.toString)).getD ".")
    | .error _ => pure dir
  let suite ← match Cases.decode dir text with
    | .ok suite => pure suite
    | .error error => stop exitUsage s!"{path}: {error}"
  let suite ← if !legacy then pure suite else do
    let resolve (file : String) : IO String := do
      match ← (IO.FS.realPath file).toBaseIO with
      | .ok real => pure real.toString
      | .error _ => pure file
    let cases ← suite.cases.mapM fun case => do pure { case with source := ← resolve case.source }
    let root ← match cases.head? with
      | some case => pure (((System.FilePath.parent case.source).map (·.toString)).getD suite.root)
      | none => pure suite.root
    pure { suite with cases, root }
  let root := options.root.getD suite.root
  let origin := if options.root.isSome then "--root" else s!"the `root` of {path}"
  if !(← System.FilePath.pathExists root) then
    stop exitToolFailure s!"the source root {root} ({origin}) does not exist"
  if !(← System.FilePath.isDir root) then
    stop exitToolFailure s!"the source root {root} ({origin}) is not a directory"
  let vm ← tool (findVm options.vm)
  let mut cache : Cache := {}
  let mut passed := 0
  let mut failed := 0
  let mut disagreed := 0
  let mut tools := 0
  let mut stopped := 0
  for case in suite.cases do
    let (outcome, next) ← match ← ((runCase vm root options.stdlib options.trace case).run cache).toBaseIO with
      | .ok result => pure result
      | .error error => pure (Outcome.toolFailure (toString error), cache)
    cache := next
    match outcome with
    | .passed detail limited =>
        passed := passed + 1
        if limited then stopped := stopped + 1
        say s!"ok    {printableLine case.name}: {printableLine detail}"
    | .failed reason =>
        failed := failed + 1
        say s!"FAIL  {printableLine case.name}: {printableLine reason}"
    | .disagreed reason production vmObservation target reference =>
        disagreed := disagreed + 1
        say s!"DIFF  {printableLine case.name}: the executors disagree: {printableLine reason}\n        production:      {printableLine (describe production)}\n        conformance:     {printableLine (describe vmObservation)}\n        target model:    {printableLine (describe target)}\n        reference:       {printableLine (describe reference)}"
    | .toolFailure reason =>
        tools := tools + 1
        say s!"ERROR {printableLine case.name}: tool failure: {printableLine reason}"
  let beyond := if stopped == 0 then "" else
    s!"; {stopped} passed on the reference and the production executor alone, past a limit of the other two"
  say s!"{Render.count suite.cases.length "case"}: {passed} passed, {failed} failed, {disagreed} disagreed, {Render.count tools "tool failure"}{beyond}"
  return if tools > 0 then exitToolFailure else if disagreed > 0 then exitDisagreed
    else if failed > 0 then exitCaseFailed else exitOk

/-! ## Entry point -/

def dispatch : List String → CliM UInt32
  | [] => do warn helpText; return exitUsage
  | "help" :: _ | "--help" :: _ | "-h" :: _ => do say helpText; return exitOk
  | ["--version"] | ["version"] => do
      let commit := match ← builtFrom with
        | some commit => s!", commit {printableLine commit}"
        | none => ""
      say s!"firth {version} (language {languageVersion}, Gamma {gammaVersion}, target {targetVersion}{commit})"
      return exitOk
  | command :: rest => do
      let allowed := match command with
        | "check" => ["--root", "--stdlib", "--json"]
        | "run" => ["--root", "--stdlib", "--entry", "--stack", "--fuel", "--memory", "--vm", "--"]
        | "build" => ["--root", "--stdlib", "--entry", "-o", "--vm"]
        | "test" => ["--root", "--stdlib", "--vm", "--trace"]
        | _ => []
      if allowed.isEmpty then stop exitUsage s!"unknown command `{command}`; see `firth help`"
      let options ← match parseOptions allowed rest {} with
        | .ok options => pure options
        | .error error => stop exitUsage s!"{command}: {error}"
      match command with
      | "check" => check options
      | "build" => build options
      | "run" => run options
      | _ => test options

/-- The status of a command, with any exception that escapes it reported as a
tool failure. -/
def statusOf (args : List String) : IO UInt32 := do
  match ← (dispatch args).run.toBaseIO with
  | .ok (.ok status) => return status
  | .ok (.error { status, message }) =>
      warn s!"firth: {printableLine message}"
      if status == exitUsage then warn "Run `firth help` for usage."
      return status
  | .error error =>
      warn s!"firth: internal error: {printableLine (toString error)}"
      return exitToolFailure

/-- Runs the command, flushes standard output and exits with its status.
`runVm` leaves no thread or pipe behind, so the exit (which flushes every
open stream) has nothing to wait on. -/
def main (args : List String) : IO UInt32 := do
  let status ← statusOf args
  -- Anything still buffered is flushed here, where a failure can be seen,
  -- rather than lost at exit.
  let flushed : IO Unit := do (← IO.getStdout).flush
  let status ← match ← flushed.toBaseIO with
    | .ok () => pure status
    | .error _ => pure exitStdoutClosed
  IO.Process.exit status.toUInt8

end Firth.Cli

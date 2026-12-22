import Firth.ProgramLogic

/-!
The I/O primitives against results written by hand from
`dec.real-software-direction` section 4, not taken from the code. Each case
runs the primitive's delta as `standardGamma` registers it, on a stack that
also has a value beneath the `World`, which must come back untouched.

The `#guard !` lines plant bugs: deltas that differ from the kernel's in one
way each, which these cases must reject.
-/

namespace Firth.WorldTest

open Firth.Interpreter
open Firth.World
open Firth.Logic

private def b (text : String) : Bytes := text.toUTF8.data.toList

/-- Three arguments, one of them not UTF-8; a writable file, a read-only one
and one that cannot be read. -/
private def world : State :=
  { stdin := b "a b\r\n\nlast"
    args := [b "-l", [], [255, 254]]
    files := [(b "in.txt", { contents := some (b "x\ny"), writable := true }),
      (b "ro.txt", { contents := some (b "keep"), writable := false }),
      (b "secret", { contents := none, writable := false })]
    stdout := b "out", stderr := b "err" }

private def text (value : String) : Value := .literal (.text (b value))
private def bool (value : Bool) : Value := .literal (.bool value)
private def int (value : Int) : Value := .literal (.int value)

/-- A primitive, the values above the `World`, the `World`, and the values and
`World` that must come back. Tops of stacks come first. -/
private structure Case where
  name : Prim
  above : List Value := []
  before : State := world
  result : List Value := []
  after : State := world

/-- The value under every `World`. -/
private def beneath : Value := int 99

private def Case.holds (test : Case) (delta : Stack → Option Stack) : Bool :=
  delta (test.above ++ [.world test.before, beneath]) ==
    some (test.result ++ [.world test.after, beneath])

private def cases : List Case := [
  -- A line keeps its `\n`, and a `\r` before it is an ordinary byte.
  { name := .io .readLine, result := [bool true, text "a b\r\n"]
    after := { world with stdin := b "\nlast" } },
  -- An empty line is not the end of input.
  { name := .io .readLine, before := { world with stdin := b "\nlast" }
    result := [bool true, text "\n"], after := { world with stdin := b "last" } },
  -- A last line without a `\n` is still a line.
  { name := .io .readLine, before := { world with stdin := b "last" }
    result := [bool true, text "last"], after := { world with stdin := [] } },
  -- The end of input.
  { name := .io .readLine, before := { world with stdin := [] }
    result := [bool false, text ""], after := { world with stdin := [] } },
  -- Bytes that are not UTF-8 are read as they are.
  { name := .io .readLine, before := { world with stdin := [255, 0, 10, 7] }
    result := [bool true, .literal (.text [255, 0, 10])], after := { world with stdin := [7] } },
  { name := .io .readAll, result := [text "a b\r\n\nlast"], after := { world with stdin := [] } },
  { name := .io .readAll, before := { world with stdin := [] }, result := [text ""]
    after := { world with stdin := [] } },
  -- Output goes after what was written before, and only to its own stream.
  { name := .io .writeOut, above := [text "!\n"], after := { world with stdout := b "out!\n" } },
  { name := .io .writeOut, above := [text ""] },
  { name := .io .writeErr, above := [text "!\n"], after := { world with stderr := b "err!\n" } },
  { name := .io .argCount, result := [int 3] },
  { name := .io .argCount, before := { world with args := [] }, result := [int 0]
    after := { world with args := [] } },
  { name := .io .arg, above := [int 0], result := [bool true, text "-l"] },
  -- An argument that is empty is there.
  { name := .io .arg, above := [int 1], result := [bool true, text ""] },
  { name := .io .arg, above := [int 2], result := [bool true, .literal (.text [255, 254])] },
  -- One past the end, and before the start.
  { name := .io .arg, above := [int 3], result := [bool false, text ""] },
  { name := .io .arg, above := [int (-1)], result := [bool false, text ""] },
  { name := .io .readFile, above := [text "in.txt"], result := [bool true, text "x\ny"] },
  { name := .io .readFile, above := [text "ro.txt"], result := [bool true, text "keep"] },
  -- Missing, unreadable, and the two kinds of name no file can have.
  { name := .io .readFile, above := [text "in"], result := [bool false, text ""] },
  { name := .io .readFile, above := [text "secret"], result := [bool false, text ""] },
  { name := .io .readFile, above := [text ""], result := [bool false, text ""] },
  { name := .io .readFile, above := [text "in.txt\x00"], result := [bool false, text ""] },
  -- Contents lie above the name. The whole file is replaced.
  { name := .io .writeFile, above := [text "z", text "in.txt"], result := [bool true]
    after := { world with files := [
      (b "in.txt", { contents := some (b "z"), writable := true }),
      (b "ro.txt", { contents := some (b "keep"), writable := false }),
      (b "secret", { contents := none, writable := false })] } },
  -- A new file, in its place in the order.
  { name := .io .writeFile, above := [text "", text "new"], result := [bool true]
    after := { world with files := [
      (b "in.txt", { contents := some (b "x\ny"), writable := true }),
      (b "new", { contents := some [], writable := true }),
      (b "ro.txt", { contents := some (b "keep"), writable := false }),
      (b "secret", { contents := none, writable := false })] } },
  -- Read-only, and names no file can have: the world does not change.
  { name := .io .writeFile, above := [text "z", text "ro.txt"], result := [bool false] },
  { name := .io .writeFile, above := [text "z", text "secret"], result := [bool false] },
  { name := .io .writeFile, above := [text "z", text ""], result := [bool false] },
  { name := .io .writeFile, above := [text "z", text "a\x00b"], result := [bool false] }]

private def registered (name : Prim) : Stack → Option Stack :=
  match (standardGamma []).primitive name with
  | some specification => specification.delta
  | none => fun _ => none

private def ioNames : List Prim :=
  [(.io .readLine), (.io .readAll), (.io .writeOut), (.io .writeErr), (.io .argCount), (.io .arg), (.io .readFile),
    (.io .writeFile)]

/-- The names of the primitives whose delta is not the one the cases want. -/
private def failing (delta : Prim → Stack → Option Stack) : List Prim :=
  ioNames.filter fun name => !(cases.filter (·.name == name)).all (·.holds (delta name))

#guard failing registered == []

-- Every primitive has a case, and every case names a primitive.
#guard ioNames.all fun name => cases.any (·.name == name)
#guard cases.all fun test => ioNames.contains test.name

-- A wrong argument, or no `World` in its place, is no input at all.
#guard ioNames.all fun name => (registered name []).isNone
#guard (registered (.io .writeOut) [int 1, .world world]).isNone
#guard (registered (.io .arg) [text "0", .world world]).isNone
#guard (registered (.io .readLine) [text "a", .world world]).isNone

-- No primitive makes or discards a `World`, and each has a source name.
#guard ((standardGamma []).primitive (.named "makeWorld")).isNone
#guard ((standardGamma []).primitive (.named "consumeWorld")).isNone
#guard ioNames.all fun name => surfacePrimitives.any (·.2 == name)

/-! ### Planted bugs -/

/-- The registered deltas with one replaced. -/
private def planted (name : Prim) (delta : Stack → Option Stack) : Prim → Stack → Option Stack :=
  fun other => if other == name then delta else registered other

private def readLineWith (split : Bytes → Bytes × Bytes) (ok : Bytes → Bytes → Bool) :
    Stack → Option Stack
  | .world world :: rest =>
      let (line, left) := split world.stdin
      some (.literal (.bool (ok world.stdin line)) :: .literal (.text line) ::
        .world { world with stdin := left } :: rest)
  | _ => none

private def lineIsNotEmpty (_ line : Bytes) : Bool := !line.isEmpty

-- The harness itself: the kernel's own parts, put together this way, pass.
#guard failing (planted (.io .readLine) (readLineWith splitLine lineIsNotEmpty)) == []

/-- Drops the `\n` it splits at. -/
private def splitDroppingNewline (bytes : Bytes) : Bytes × Bytes :=
  (bytes.takeWhile (· != 10), (bytes.dropWhile (· != 10)).drop 1)

#guard failing (planted (.io .readLine) (readLineWith splitDroppingNewline lineIsNotEmpty)) ==
  [(.io .readLine)]

/-- Leaves the `\n` at the start of what follows. -/
private def splitBeforeNewline (bytes : Bytes) : Bytes × Bytes :=
  (bytes.takeWhile (· != 10), bytes.dropWhile (· != 10))

#guard failing (planted (.io .readLine) (readLineWith splitBeforeNewline lineIsNotEmpty)) ==
  [(.io .readLine)]

/-- Reads `\r\n` as `\n`. -/
private def splitFoldingReturn (bytes : Bytes) : Bytes × Bytes :=
  let (line, rest) := splitLine bytes
  (line.filter (· != 13), rest)

#guard failing (planted (.io .readLine) (readLineWith splitFoldingReturn lineIsNotEmpty)) ==
  [(.io .readLine)]

-- Takes a last line without a `\n` for the end of input.
#guard failing (planted (.io .readLine) (readLineWith splitLine fun _ line => line.contains 10)) ==
  [(.io .readLine)]

-- Writes to the wrong stream.
#guard failing (planted (.io .writeErr) (ioPrim .writeOut).toSpec.delta) == [(.io .writeErr)]

-- Takes the name for the contents.
#guard failing (planted (.io .writeFile) fun
    | contents :: name :: rest => (ioPrim .writeFile).toSpec.delta (name :: contents :: rest)
    | _ => none) == [(.io .writeFile)]

-- Counts arguments from 1, and wraps a negative index to the end.
#guard failing (planted (.io .arg) fun
    | .literal (.int index) :: rest => (ioPrim .arg).toSpec.delta (int (index - 1) :: rest)
    | _ => none) == [(.io .arg)]
#guard failing (planted (.io .arg) fun
    | .literal (.int index) :: rest =>
        (ioPrim .arg).toSpec.delta (int (if index < 0 then index + 3 else index) :: rest)
    | _ => none) == [(.io .arg)]

/-! ### A proof about an I/O program

`prim io.read-all prim io.write-out` writes all its input to standard output,
whatever the input and the rest of the world, in two steps. -/

theorem copy_runs {dictionary : Dictionary} {costs : CostTable} (start : State)
    (tail : Stack) :
    Runs Firth.Logic.int64Gamma dictionary costs
      (.cons (.prim (.io .readAll)) (.cons (.prim (.io .writeOut)) .empty))
      (.world start :: tail)
      (.world { start with stdin := [], stdout := start.stdout ++ start.stdin } :: tail) 2
      (costs.primitive (.io .readAll) + costs.primitive (.io .writeOut)) :=
  runs_append (runs_ioReadAll start tail)
    (runs_ioWriteOut start.stdin { start with stdin := [] } tail)

#print axioms copy_runs
#print axioms State.readLine_ok_iff
#print axioms State.readFile_writeFile
#print axioms State.writeFile_failed

end Firth.WorldTest

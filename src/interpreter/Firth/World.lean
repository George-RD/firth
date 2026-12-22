/-!
The state a `World` value carries (`dec.real-software-direction` section 4,
`dec.world-primitives`): the input not yet read, the arguments, the files and
everything written so far. A `World` in the reference interpreter is this
state, so each I/O primitive is an ordinary function on the stack: it takes
the state out of the `World` on the stack and puts the next state back.

Nothing here performs an effect. The reference interpreter runs on a world
its caller states, and a caller that performs real effects is a host outside
this file. Every function is total and deterministic, and text is bytes: no
function decodes UTF-8, and `\r` is an ordinary byte.
-/

namespace Firth.World

/-- The bytes of a text, a line, a file name or a file. -/
abbrev Bytes := List UInt8

/-- Bytewise lexicographic order: the first differing byte decides, and a
proper prefix comes first. -/
def bytesLt : Bytes → Bytes → Bool
  | [], [] => false
  | [], _ :: _ => true
  | _ :: _, [] => false
  | left :: lefts, right :: rights =>
      if left.toNat < right.toNat then true
      else if right.toNat < left.toNat then false
      else bytesLt lefts rights

/-- The bytes written to a stream, in the order written: `bytes`. They are held
last byte first, so that a write costs time in the bytes it adds and not in all
those before it. That is the only difference from `Bytes`: `bytes` and
`ofBytes` are inverse to each other, so two outputs are equal exactly when
their bytes are, and a `Bytes` can be given where an `Output` is expected. -/
structure Output where
  reversed : Bytes
  deriving BEq, DecidableEq, Repr, Inhabited

def Output.bytes (output : Output) : Bytes := output.reversed.reverse

def Output.ofBytes (bytes : Bytes) : Output := ⟨bytes.reverse⟩

instance : Coe Bytes Output := ⟨Output.ofBytes⟩

/-- The output with `text` written after it. -/
def Output.append (output : Output) (text : Bytes) : Output :=
  ⟨text.reverseAux output.reversed⟩

instance : HAppend Output Bytes Output := ⟨Output.append⟩

/-- One file. `contents` is `none` for a name that exists but cannot be read
(a directory, or a file the program may not open). -/
structure FileEntry where
  contents : Option Bytes
  writable : Bool
  deriving BEq, DecidableEq, Repr

/-- The outside world, as a program can see and change it. -/
structure State where
  /-- Standard input not yet read. -/
  stdin : Bytes
  /-- The program's arguments, without its own name. -/
  args : List Bytes
  /-- The files by name, strictly increasing in `bytesLt`. A name not listed
  does not exist, and writing it creates it. -/
  files : List (Bytes × FileEntry)
  /-- Every byte written to standard output, in order. -/
  stdout : Output
  /-- Every byte written to standard error, in order. -/
  stderr : Output
  deriving BEq, DecidableEq, Repr, Inhabited

/-- A name a file can have: not empty and holding no zero byte. -/
def validName (name : Bytes) : Bool := !name.isEmpty && !name.contains 0

/-- The entry under a name, if there is one. -/
def lookup : List (Bytes × FileEntry) → Bytes → Option FileEntry
  | [], _ => none
  | (other, entry) :: rest, name => if other = name then some entry else lookup rest name

/-- The files with the entry under `name` added or replaced, in order. -/
def insert : List (Bytes × FileEntry) → Bytes → FileEntry → List (Bytes × FileEntry)
  | [], name, entry => [(name, entry)]
  | (other, old) :: rest, name, entry =>
      if other = name then (name, entry) :: rest
      else if bytesLt name other then (name, entry) :: (other, old) :: rest
      else (other, old) :: insert rest name entry

/-- The first line with its `\n` (byte 10), or everything when there is no
`\n`; and what follows it. -/
def splitLine (bytes : Bytes) : Bytes × Bytes :=
  match bytes.dropWhile (· != 10) with
  | [] => (bytes, [])
  | newline :: rest => (bytes.takeWhile (· != 10) ++ [newline], rest)

/-- Read one line, its `\n` kept. The flag is `false` only at the end of
input, where the line is empty; a last line without a `\n` is still a line. -/
def State.readLine (world : State) : State × Bytes × Bool :=
  let (line, rest) := splitLine world.stdin
  ({ world with stdin := rest }, line, !line.isEmpty)

/-- Read all the input that is left. -/
def State.readAll (world : State) : State × Bytes :=
  ({ world with stdin := [] }, world.stdin)

def State.writeOut (world : State) (text : Bytes) : State :=
  { world with stdout := world.stdout ++ text }

def State.writeErr (world : State) (text : Bytes) : State :=
  { world with stderr := world.stderr ++ text }

/-- The number of arguments, or nothing at 2^63 or more, which is no `Int` of
the target. No host can pass that many, so this is a fault in principle
only. -/
def State.argCount (world : State) : Option Int :=
  if world.args.length < 2 ^ 63 then some world.args.length else none

/-- The argument at an index from 0; `false` when there is none there. -/
def State.arg (world : State) (index : Int) : Bytes × Bool :=
  if index < 0 then ([], false)
  else match world.args[index.toNat]? with
    | some argument => (argument, true)
    | none => ([], false)

/-- The contents of a file; `false` when the name is not a valid one, does
not exist, or cannot be read. -/
def State.readFile (world : State) (name : Bytes) : Bytes × Bool :=
  if validName name then
    match lookup world.files name with
    | some { contents := some contents, .. } => (contents, true)
    | _ => ([], false)
  else ([], false)

/-- Replace the whole contents of a file, creating it if it does not exist.
When the name is not a valid one or the file cannot be written, the flag is
`false` and the world is unchanged. -/
def State.writeFile (world : State) (name contents : Bytes) : State × Bool :=
  if validName name then
    match lookup world.files name with
    | some { writable := false, .. } => (world, false)
    | _ => ({ world with
              files := insert world.files name { contents := some contents, writable := true } },
            true)
  else (world, false)

/-! ### Facts about the model

These say that the functions above mean what their comments say. -/

@[simp] theorem Output.bytes_ofBytes (bytes : Bytes) : (ofBytes bytes).bytes = bytes := by
  simp [Output.bytes, ofBytes]

@[simp] theorem Output.ofBytes_bytes (output : Output) : ofBytes output.bytes = output := by
  simp [Output.bytes, ofBytes]

/-- Two outputs with the same bytes are the same output. -/
theorem Output.bytes_inj {left right : Output} : left.bytes = right.bytes ↔ left = right := by
  constructor
  · intro same
    rw [← ofBytes_bytes left, same, ofBytes_bytes]
  · exact congrArg _

@[simp] theorem Output.bytes_append (output : Output) (text : Bytes) :
    (output ++ text).bytes = output.bytes ++ text := by
  show (text.reverseAux output.reversed).reverse = output.reversed.reverse ++ text
  simp [List.reverseAux_eq]

/-- A write to standard output adds the bytes at its end and changes nothing
else. -/
theorem State.writeOut_spec (world : State) (text : Bytes) :
    (world.writeOut text).stdout.bytes = world.stdout.bytes ++ text ∧
      { world.writeOut text with stdout := world.stdout } = world :=
  ⟨Output.bytes_append _ _, rfl⟩

/-- The same for standard error. -/
theorem State.writeErr_spec (world : State) (text : Bytes) :
    (world.writeErr text).stderr.bytes = world.stderr.bytes ++ text ∧
      { world.writeErr text with stderr := world.stderr } = world :=
  ⟨Output.bytes_append _ _, rfl⟩

/-- Reading a line loses no byte: the line and what follows are the input. -/
theorem splitLine_append (bytes : Bytes) :
    (splitLine bytes).1 ++ (splitLine bytes).2 = bytes := by
  unfold splitLine
  split
  · simp
  · rename_i newline rest h
    rw [List.append_assoc, List.singleton_append, ← h, List.takeWhile_append_dropWhile]

/-- `readLine` reports the end of input exactly when no input is left. -/
theorem State.readLine_ok_iff (world : State) :
    world.readLine.2.2 = false ↔ world.stdin = [] := by
  have whole := splitLine_append world.stdin
  constructor
  · intro ended
    have line : (splitLine world.stdin).1 = [] := by simpa [State.readLine] using ended
    rw [line, List.nil_append] at whole
    unfold splitLine at line
    split at line
    · exact line
    · simp at line
  · intro empty
    simp [State.readLine, empty, splitLine]

theorem lookup_insert_self (files : List (Bytes × FileEntry)) (name : Bytes)
    (entry : FileEntry) : lookup (insert files name entry) name = some entry := by
  induction files with
  | nil => simp [insert, lookup]
  | cons head rest ih =>
      obtain ⟨other, old⟩ := head
      by_cases same : other = name
      · simp [insert, lookup, same]
      · by_cases before : bytesLt name other = true
        · simp [insert, lookup, same, before]
        · simp [insert, lookup, same, before, ih]

theorem lookup_insert_other (files : List (Bytes × FileEntry)) {name other : Bytes}
    (entry : FileEntry) (different : other ≠ name) :
    lookup (insert files name entry) other = lookup files other := by
  have different' : name ≠ other := Ne.symm different
  induction files with
  | nil => simp [insert, lookup, different']
  | cons head rest ih =>
      obtain ⟨first, old⟩ := head
      by_cases same : first = name
      · simp [insert, lookup, same, different']
      · by_cases before : bytesLt name first = true
        · simp [insert, lookup, same, before, different']
        · simp [insert, lookup, same, before, ih]

/-- What was written is what is read back, and no other file changes. -/
theorem State.readFile_writeFile (world : State) {name contents : Bytes}
    (written : (world.writeFile name contents).2 = true) :
    (world.writeFile name contents).1.readFile name = (contents, true) ∧
      ∀ other, other ≠ name →
        (world.writeFile name contents).1.readFile other = world.readFile other := by
  unfold State.writeFile at written ⊢
  split at written
  · rename_i valid
    rw [if_pos valid]
    split at written
    · cases written
    · refine ⟨by simp [State.readFile, valid, lookup_insert_self], ?_⟩
      intro other different
      simp [State.readFile, lookup_insert_other _ _ different]
  · cases written

/-- A failed write leaves the world as it was. -/
theorem State.writeFile_failed (world : State) {name contents : Bytes}
    (failed : (world.writeFile name contents).2 = false) :
    (world.writeFile name contents).1 = world := by
  unfold State.writeFile at failed ⊢
  split at failed
  · rename_i valid
    rw [if_pos valid]
    split at failed
    · rfl
    · cases failed
  · rename_i invalid
    rw [if_neg invalid]

end Firth.World

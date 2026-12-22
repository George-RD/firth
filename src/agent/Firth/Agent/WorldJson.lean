import Firth.World
import agent.Firth.Agent.JsonMembers

/-!
The JSON form of a world's state, which every host shares:

```json
{"stdin": "a b\nc", "args": ["-l"],
 "files": [{"name": "in.txt", "contents": "x\n"},
           {"name": "ro.txt", "contents": "y", "writable": false},
           {"name": "secret", "unreadable": true}],
 "stdout": "", "stderr": ""}
```

A byte string is a text in the form of `textJson`: a JSON string when it is
UTF-8, and `{"bytes": [...]}` otherwise. Every member is required but
`writable`, which is `true` when left out. A file has exactly one of
`contents` and `"unreadable": true`. `files` is an array, so that a name need
not be UTF-8, in strictly increasing bytewise order of its names.
-/

namespace Firth.Agent

open Lean
open Firth.World (State FileEntry Bytes validName bytesLt)

private def fileJson : Bytes × FileEntry → Json
  | (name, entry) =>
      let contents := match entry.contents with
        | some bytes => ("contents", textJson bytes)
        | none => ("unreadable", .bool true)
      Json.mkObj ([("name", textJson name), contents] ++
        if entry.writable then [] else [("writable", .bool false)])

def worldJson (world : State) : Json := Json.mkObj [
  ("stdin", textJson world.stdin),
  ("args", .arr (world.args.map textJson).toArray),
  ("files", .arr (world.files.map fileJson).toArray),
  ("stdout", textJson world.stdout.bytes),
  ("stderr", textJson world.stderr.bytes)]

/-- The members of an object, all of them among `allowed`. -/
private def worldMembers (context : String) (allowed : List String) :
    Json → Except String (List (String × Json))
  | .obj members =>
      match members.toList.find? fun (key, _) => !allowed.contains key with
      | some (key, _) => .error s!"{context}: unknown member {key}"
      | none => .ok members.toList
  | _ => .error s!"{context}: expected an object"

private def worldMember (context name : String) (members : List (String × Json)) :
    Except String Json :=
  match members.find? (·.1 == name) with
  | some (_, value) => .ok value
  | none => .error s!"{context}: missing member {name}"

private def worldArray (context : String) : Json → Except String (List Json)
  | .arr items => .ok items.toList
  | _ => .error s!"{context}: expected an array"

private def decodeFileJson (context : String) (json : Json) : Except String (Bytes × FileEntry) := do
  let members ← worldMembers context ["name", "contents", "unreadable", "writable"] json
  let name ← decodeTextJson s!"{context}.name" (← worldMember context "name" members)
  if !validName name then
    throw s!"{context}.name: a file name is not empty and holds no zero byte"
  let contents ← match members.find? (·.1 == "contents"), members.find? (·.1 == "unreadable") with
    | some (_, value), none => some <$> decodeTextJson s!"{context}.contents" value
    | none, some (_, .bool true) => pure none
    | _, _ => throw s!"{context}: expected exactly one of contents and \"unreadable\": true"
  let writable ← match members.find? (·.1 == "writable") with
    | none => pure true
    | some (_, .bool value) => pure value
    | some _ => throw s!"{context}.writable: expected bool"
  pure (name, { contents, writable })

/-- Reads the form `worldJson` writes. Files out of order, or two under one
name, are refused. -/
def decodeWorldJson (context : String) (json : Json) : Except String State := do
  let members ← worldMembers context ["stdin", "args", "files", "stdout", "stderr"] json
  let text (name : String) : Except String Bytes := do
    decodeTextJson s!"{context}.{name}" (← worldMember context name members)
  let args ← (← worldArray s!"{context}.args" (← worldMember context "args" members)).mapM
    (decodeTextJson s!"{context}.args[]")
  let files ← (← worldArray s!"{context}.files" (← worldMember context "files" members)).mapM
    (decodeFileJson s!"{context}.files[]")
  if !((files.zip (files.drop 1)).all fun (left, right) => bytesLt left.1 right.1) then
    throw s!"{context}.files: names must be in strictly increasing bytewise order"
  pure { stdin := ← text "stdin", args, files, stdout := ← text "stdout", stderr := ← text "stderr" }

end Firth.Agent

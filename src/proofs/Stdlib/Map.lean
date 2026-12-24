import Firth.MapLogic
import compiler.Firth.ContractTarget
import exports.Stdlib.Map

/-!
# `map.get` and `map.put` of `stdlib/map.firth`

The rules of `Firth.MapLogic` hold for every type of key and value. A record is about
one exported program, so these two contracts are about the instance `Map Text Int`.
Another program's instance needs only the two facts `types_ok` and `words_ok` below,
which are lookups.

A map here is the value of a tree that is `Valid`: its keys are in the order of their
bytes, it is balanced, and it has fewer than 2^63 entries. The empty map is one
(`valid_empty`), and `map.put` leaves one, so every map these words build is.
-/

namespace Firth.Proofs.Stdlib.Map
open Firth.Interpreter Firth.Logic Firth.Logic.Map Firth.MapModel
open Firth.Compiler.ContractTarget
open Firth.Exports.Stdlib.Map

/-- The names of the instance. -/
def names : Instance where
  key := .text
  value := .int
  map := "Map(Text,Int)"
  node := "map.Node..std!!map(Text,Int)"
  option := "Option(Int)"
  getBy := "map.get-by[Text,Int]"
  putBy := "map.put-by[Text,Int]"
  height := "map.height..std!!map[Text,Int]"
  taller := "map.taller?..std!!map[Text,Int]"
  join := "map.join..std!!map[Text,Int]"
  balance := "map.balance..std!!map[Text,Int]"
  turnRight := "map.turn-right..std!!map[Text,Int]"
  turnLeft := "map.turn-left..std!!map[Text,Int]"
  leanLeft := "map.lean-left..std!!map[Text,Int]"
  leanRight := "map.lean-right..std!!map[Text,Int]"

theorem types_ok : Types types names := ⟨rfl, rfl, rfl, rfl, rfl⟩

/-- The exported bodies are the ones the rules are about. -/
theorem words_ok : Words dictionary names :=
  ⟨⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩, ⟨_, rfl⟩,
    ⟨_, rfl⟩⟩

abbrev Map := Tree Literal Literal

structure GetArgs where
  map : Map
  key : List UInt8

/-- `map.get` leaves `some` of a value exactly when the map has that entry. -/
def getContract : WordContract where
  Args := GetArgs
  pre a := Valid names a.map
  input a := [.literal (.text a.key), .literal (literal names a.map)]
  output a := [.literal (optional names (a.map.get textBefore (.text a.key)))]
  steps a := 73 + 114 * (a.map.size + 1).log2
  cost a := 67 + 102 * (a.map.size + 1).log2
  witness := ⟨⟨.empty, []⟩, valid_empty _⟩
  property a left := ∃ found, left = [.literal (optional names found)] ∧
    ∀ value, found = some value ↔ (.text a.key, value) ∈ a.map.entries
  property_holds a h := ⟨_, rfl, fun _ => Tree.get_eq_some textOrder ⟨_, rfl⟩ h.ordered⟩

theorem get_contract : getContract.Holds gamma dictionary defaultCosts «map.get[Int]».body :=
  fun a below h => get_text_rule types_ok words_ok h a.key below

structure PutArgs where
  map : Map
  key : List UInt8
  value : Int

/-- `after` is `map` with `value` under `key`: a map with that entry and those of `map`
under other keys, so `map.get` finds `value` under `key` and what it found before under
every other key. -/
structure Put (map : Map) (key : List UInt8) (value : Int) (after : Map) : Prop where
  valid : Valid names after
  entries : ∀ entry, entry ∈ after.entries ↔
    entry = (.text key, .int value) ∨ entry ∈ map.entries ∧ entry.1 ≠ .text key
  get : ∀ other, after.get textBefore (.text other) =
    if other = key then some (.int value) else map.get textBefore (.text other)

theorem put_put {map : Map} {key : List UInt8} {value : Int} (h : Valid names map)
    (room : map.size + 1 < 2 ^ 63) :
    Put map key value (map.put textBefore (.text key) (.int value)) where
  valid := h.put rfl _ rfl room
  entries _ := Tree.mem_put textOrder ⟨_, rfl⟩ h.ordered
  get other := by
    rw [Tree.get_put textOrder ⟨_, rfl⟩ ⟨_, rfl⟩ h.ordered]; simp only [Literal.text.injEq]

/-- `map.put` leaves a map in which the key has the value and every other key what it
had, and which has no other entries. -/
def putContract : WordContract where
  Args := PutArgs
  pre a := Valid names a.map ∧ a.map.size + 1 < 2 ^ 63
  input a := [.literal (.int a.value), .literal (.text a.key), .literal (literal names a.map)]
  output a := [.literal (literal names (a.map.put textBefore (.text a.key) (.int a.value)))]
  steps a := 500 + 852 * (a.map.size + 1).log2
  cost a := 489 + 830 * (a.map.size + 1).log2
  witness := ⟨⟨.empty, [], 0⟩, valid_empty _, by decide⟩
  property a left := ∃ after : Map, left = [.literal (literal names after)] ∧
    Put a.map a.key a.value after
  property_holds _ h := ⟨_, rfl, put_put h.1 h.2⟩

theorem put_contract : putContract.Holds gamma dictionary defaultCosts «map.put[Int]».body :=
  fun a below h => put_text_rule types_ok words_ok rfl h.1 a.key rfl below

/-! ## On the target -/

theorem dictionary_bodies :
    ∀ p ∈ exportPrograms words, ∃ e, dictionary p.1 = some e ∧ e.body = p.2 := by
  intro p hp
  simp only [exportPrograms, words, List.map_cons, List.map_nil, List.mem_cons,
    List.not_mem_nil, or_false] at hp
  rcases hp with rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl | rfl |
    rfl <;> exact ⟨_, rfl, rfl⟩

theorem get_target : TargetHolds getContract (exportPrograms words) "map.get[Int]" types :=
  targetHolds_of_holds get_contract dictionary_bodies (by simp [exportPrograms, words])

theorem put_target : TargetHolds putContract (exportPrograms words) "map.put[Int]" types :=
  targetHolds_of_holds put_contract dictionary_bodies (by simp [exportPrograms, words])

end Firth.Proofs.Stdlib.Map

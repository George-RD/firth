/-!
# The tree of a map

`stdlib/map.firth` holds a map as a search tree in which the heights of the two
sides of a node differ by at most one. This is that tree as a Lean type, with `get`
and `put` as the library writes them, and what is true of them:

* `put` changes the value of one key and no other (`get_put`), and keeps the keys in
  order (`ordered_put`);
* `put` keeps the tree balanced (`balanced_put`), so a tree of `n` entries is at most
  `2 · log2 (n + 1) + 1` high (`height_le`).

`Firth.MapLogic` proves that the words compute these functions.
-/

namespace Firth.MapModel

inductive Tree (α β : Type) where
  | empty
  | node (left : Tree α β) (key : α) (value : β) (right : Tree α β) (height : Int)

namespace Tree
variable {α β : Type}

/-- The height a node says it has. -/
def height : Tree α β → Int
  | empty => 0
  | node _ _ _ _ h => h

theorem height_empty : (empty : Tree α β).height = 0 := rfl
theorem height_node (l r : Tree α β) (k : α) (v : β) (h : Int) :
    (node l k v r h).height = h := rfl

/-- The entries, those of the left side first. -/
def entries : Tree α β → List (α × β)
  | empty => []
  | node l k v r _ => l.entries ++ (k, v) :: r.entries

def join (l : Tree α β) (k : α) (v : β) (r : Tree α β) : Tree α β :=
  node l k v r ((if r.height < l.height then l.height else r.height) + 1)

def turnRight (l : Tree α β) (k : α) (v : β) (r : Tree α β) : Tree α β :=
  match l with
  | empty => join l k v r
  | node a k' v' b _ => join a k' v' (join b k v r)

def turnLeft (l : Tree α β) (k : α) (v : β) (r : Tree α β) : Tree α β :=
  match r with
  | empty => join l k v r
  | node a k' v' b _ => join (join l k v a) k' v' b

/-- A left side that is not higher on its own right. -/
def leanLeft : Tree α β → Tree α β
  | empty => empty
  | m@(node l k v r _) => if l.height < r.height then turnLeft l k v r else m

/-- A right side that is not higher on its own left. -/
def leanRight : Tree α β → Tree α β
  | empty => empty
  | m@(node l k v r _) => if r.height < l.height then turnRight l k v r else m

def balance (l : Tree α β) (k : α) (v : β) (r : Tree α β) : Tree α β :=
  if 1 < l.height - r.height then turnRight l.leanLeft k v r
  else if l.height - r.height < -1 then turnLeft l k v r.leanRight
  else join l k v r

/-- The value of a key, where `before` is the order of the keys. -/
def get (before : α → α → Bool) (key : α) : Tree α β → Option β
  | empty => none
  | node l k v r _ =>
    if before key k then l.get before key
    else if before k key then r.get before key
    else some v

def put (before : α → α → Bool) (key : α) (value : β) : Tree α β → Tree α β
  | empty => join empty key value empty
  | node l k v r h =>
    if before key k then balance (l.put before key value) k v r
    else if before k key then balance l k v (r.put before key value)
    else node l k value r h

/-! ## The heights -/

/-- Each node says its height, and its sides differ by at most one. -/
def Balanced : Tree α β → Prop
  | empty => True
  | node l _ _ r h => l.Balanced ∧ r.Balanced ∧ h = max l.height r.height + 1 ∧
      l.height ≤ r.height + 1 ∧ r.height ≤ l.height + 1

theorem Balanced.nonneg : ∀ {m : Tree α β}, m.Balanced → 0 ≤ m.height
  | empty, _ => by simp [height_empty]
  | node l k v r h, hm => by
    have := hm.1.nonneg
    have := hm.2.1.nonneg
    have := hm.2.2.1
    simp only [height_node]; omega

theorem height_join (l r : Tree α β) (k : α) (v : β) :
    (join l k v r).height = max l.height r.height + 1 := by
  simp only [join, height_node]; split <;> omega

theorem balanced_join {l r : Tree α β} (k : α) (v : β) (hl : l.Balanced) (hr : r.Balanced)
    (h : l.height ≤ r.height + 1 ∧ r.height ≤ l.height + 1) : (join l k v r).Balanced :=
  ⟨hl, hr, height_join l r k v, h.1, h.2⟩

/-- What `balance` gives: a balanced tree, no lower than the higher side and at most one
higher than it. -/
def Rebuilt (l r m : Tree α β) : Prop :=
  m.Balanced ∧ max l.height r.height ≤ m.height ∧ m.height ≤ max l.height r.height + 1 ∧
    (l.height ≤ r.height + 1 → r.height ≤ l.height + 1 →
      m.height = max l.height r.height + 1)

/-- Two sides joined, each made of two trees whose heights differ by at most one. -/
theorem balanced_double {a b c d : Tree α β} (k₁ k₂ k₃ : α) (v₁ v₂ v₃ : β) (ha : a.Balanced)
    (hb : b.Balanced) (hc : c.Balanced) (hd : d.Balanced)
    (h₁ : a.height ≤ b.height + 1 ∧ b.height ≤ a.height + 1)
    (h₂ : c.height ≤ d.height + 1 ∧ d.height ≤ c.height + 1)
    (h : max a.height b.height = max c.height d.height) :
    (join (join a k₁ v₁ b) k₂ v₂ (join c k₃ v₃ d)).Balanced ∧
      (join (join a k₁ v₁ b) k₂ v₂ (join c k₃ v₃ d)).height = max a.height b.height + 2 := by
  have left := height_join a b k₁ v₁
  have right := height_join c d k₃ v₃
  refine ⟨balanced_join _ _ (balanced_join _ _ ha hb h₁) (balanced_join _ _ hc hd h₂) ?_, ?_⟩
  · rw [left, right, h]; omega
  · rw [height_join, left, right, h]; omega

theorem rebuilt_right {l r : Tree α β} (k : α) (v : β) (hl : l.Balanced) (hr : r.Balanced)
    (h : l.height = r.height + 2) : Rebuilt l r (turnRight l.leanLeft k v r) := by
  have hr0 := hr.nonneg
  suffices (turnRight l.leanLeft k v r).Balanced ∧
      r.height + 2 ≤ (turnRight l.leanLeft k v r).height ∧
      (turnRight l.leanLeft k v r).height ≤ r.height + 3 by
    refine ⟨this.1, ?_, ?_, ?_⟩ <;> omega
  cases l with
  | empty => rw [height_empty] at h; omega
  | node a ka va b ha =>
    obtain ⟨hA, hB, hh, h1, h2⟩ := hl
    rw [height_node] at h
    subst hh
    simp only [leanLeft]
    split
    · cases b with
      | empty => have := hA.nonneg; simp only [height_empty] at *; omega
      | node c kc vc d hc =>
        obtain ⟨hC, hD, hh', h3, h4⟩ := hB
        simp only [height_node] at *
        subst hh'
        simp only [turnLeft, turnRight]
        have := balanced_double ka kc k va vc v hA hC hD hr (by omega) (by omega) (by omega)
        have high := this.2
        change Balanced (join (join a ka va c) kc vc (join d k v r)) ∧
          _ ≤ (join (join a ka va c) kc vc (join d k v r)).height ∧
          (join (join a ka va c) kc vc (join d k v r)).height ≤ _
        exact ⟨this.1, by omega, by omega⟩
    · simp only [turnRight]
      have inner := height_join b r k v
      exact ⟨balanced_join _ _ hA (balanced_join _ _ hB hr (by omega)) (by omega),
        by rw [height_join]; omega, by rw [height_join]; omega⟩

theorem rebuilt_left {l r : Tree α β} (k : α) (v : β) (hl : l.Balanced) (hr : r.Balanced)
    (h : r.height = l.height + 2) : Rebuilt l r (turnLeft l k v r.leanRight) := by
  have hl0 := hl.nonneg
  suffices (turnLeft l k v r.leanRight).Balanced ∧
      l.height + 2 ≤ (turnLeft l k v r.leanRight).height ∧
      (turnLeft l k v r.leanRight).height ≤ l.height + 3 by
    refine ⟨this.1, ?_, ?_, ?_⟩ <;> omega
  cases r with
  | empty => rw [height_empty] at h; omega
  | node a ka va b ha =>
    obtain ⟨hA, hB, hh, h1, h2⟩ := hr
    rw [height_node] at h
    subst hh
    simp only [leanRight]
    split
    · cases a with
      | empty => have := hB.nonneg; simp only [height_empty] at *; omega
      | node c kc vc d hc =>
        obtain ⟨hC, hD, hh', h3, h4⟩ := hA
        simp only [height_node] at *
        subst hh'
        simp only [turnLeft, turnRight]
        have := balanced_double k kc ka v vc va hl hC hD hB (by omega) (by omega) (by omega)
        have high := this.2
        change Balanced (join (join l k v c) kc vc (join d ka va b)) ∧
          _ ≤ (join (join l k v c) kc vc (join d ka va b)).height ∧
          (join (join l k v c) kc vc (join d ka va b)).height ≤ _
        exact ⟨this.1, by omega, by omega⟩
    · simp only [turnLeft]
      have inner := height_join l a k v
      exact ⟨balanced_join _ _ (balanced_join _ _ hl hA (by omega)) hB (by omega),
        by rw [height_join]; omega, by rw [height_join]; omega⟩

/-- `balance` of sides that differ by at most two. -/
theorem balanced_balance {l r : Tree α β} (k : α) (v : β) (hl : l.Balanced) (hr : r.Balanced)
    (h : l.height ≤ r.height + 2 ∧ r.height ≤ l.height + 2) :
    Rebuilt l r (balance l k v r) := by
  unfold balance
  split
  · exact rebuilt_right k v hl hr (by omega)
  · split
    · exact rebuilt_left k v hl hr (by omega)
    · have := height_join l r k v
      exact ⟨balanced_join k v hl hr (by omega), by omega, by omega, fun _ _ => this⟩

/-- `put` keeps the tree balanced, and makes it at most one higher. -/
theorem balanced_put (before : α → α → Bool) (key : α) (value : β) : ∀ {m : Tree α β},
    m.Balanced → (m.put before key value).Balanced ∧
      m.height ≤ (m.put before key value).height ∧
      (m.put before key value).height ≤ m.height + 1
  | empty, _ => by simp [put, join, Balanced, height_empty, height_node]
  | node l k v r h, hm => by
    obtain ⟨hl, hr, hh, h1, h2⟩ := hm
    simp only [put]
    split
    · have ih := balanced_put before key value hl
      obtain ⟨hb, h3, h4, h5⟩ := balanced_balance k v ih.1 hr (by omega)
      refine ⟨hb, ?_⟩
      clear hl hr hb
      simp only [height_node]
      omega
    · split
      · have ih := balanced_put before key value hr
        obtain ⟨hb, h3, h4, h5⟩ := balanced_balance k v hl ih.1 (by omega)
        refine ⟨hb, ?_⟩
        clear hl hr hb
        simp only [height_node]
        omega
      · exact ⟨⟨hl, hr, hh, h1, h2⟩, by simp only [height_node]; omega⟩

/-- How many entries it has. -/
def size (m : Tree α β) : Nat := m.entries.length

theorem size_node (l r : Tree α β) (k : α) (v : β) (h : Int) :
    (node l k v r h).size = l.size + r.size + 1 := by
  simp only [size, entries, List.length_append, List.length_cons]; omega

theorem two_pow_le_size : ∀ {m : Tree α β}, m.Balanced → 2 ^ (m.height.toNat / 2) ≤ m.size + 1
  | empty, _ => by simp [height_empty, size, entries]
  | node l k v r h, hm => by
    obtain ⟨hl, hr, hh, h1, h2⟩ := hm
    have hl0 := hl.nonneg
    have hr0 := hr.nonneg
    have ihl := two_pow_le_size hl
    have ihr := two_pow_le_size hr
    rw [size_node]
    simp only [height_node]
    by_cases small : h < 2
    · rw [show h.toNat / 2 = 0 by omega]; omega
    · have more : ∀ {side : Tree α β}, h - 2 ≤ side.height → 2 ^ (side.height.toNat / 2) ≤
          side.size + 1 → 2 ^ ((h - 2).toNat / 2) ≤ side.size + 1 := fun hs hp =>
        Nat.le_trans (Nat.pow_le_pow_right (by omega) (by omega)) hp
      have := more (by omega) ihl
      have := more (by omega) ihr
      rw [show h.toNat / 2 = (h - 2).toNat / 2 + 1 by omega, Nat.pow_succ]
      omega

/-- A map of `n` entries is at most `2 · log2 (n + 1) + 1` high. -/
theorem height_le {m : Tree α β} (h : m.Balanced) :
    m.height.toNat ≤ 2 * (m.size + 1).log2 + 1 := by
  have := (Nat.le_log2 (by omega)).mpr (two_pow_le_size h)
  omega

/-! ## The entries -/

@[simp] theorem entries_join (l r : Tree α β) (k : α) (v : β) :
    (join l k v r).entries = l.entries ++ (k, v) :: r.entries := rfl

@[simp] theorem entries_turnRight (l r : Tree α β) (k : α) (v : β) :
    (turnRight l k v r).entries = l.entries ++ (k, v) :: r.entries := by
  cases l <;> simp [turnRight, entries]

@[simp] theorem entries_turnLeft (l r : Tree α β) (k : α) (v : β) :
    (turnLeft l k v r).entries = l.entries ++ (k, v) :: r.entries := by
  cases r <;> simp [turnLeft, entries]

@[simp] theorem entries_leanLeft (m : Tree α β) : m.leanLeft.entries = m.entries := by
  cases m with
  | empty => rfl
  | node => simp only [leanLeft]; split <;> simp [entries]

@[simp] theorem entries_leanRight (m : Tree α β) : m.leanRight.entries = m.entries := by
  cases m with
  | empty => rfl
  | node => simp only [leanRight]; split <;> simp [entries]

@[simp] theorem entries_balance (l r : Tree α β) (k : α) (v : β) :
    (balance l k v r).entries = l.entries ++ (k, v) :: r.entries := by
  unfold balance; repeat' split
  all_goals simp

/-- `put` adds at most one entry. -/
theorem size_put (before : α → α → Bool) (key : α) (value : β) : ∀ m : Tree α β,
    (m.put before key value).size ≤ m.size + 1
  | empty => by simp [put, size, entries]
  | node l k v r h => by
    have ihl := size_put before key value l
    have ihr := size_put before key value r
    simp only [size] at ihl ihr
    simp only [put]
    repeat' split
    all_goals
      simp only [size, entries_balance, entries, List.length_append, List.length_cons]
      omega

/-! ## The keys -/

/-- `before` puts the keys that `Key` holds of in one order. -/
structure Order (Key : α → Prop) (before : α → α → Bool) : Prop where
  irrefl : ∀ a, Key a → before a a = false
  trans : ∀ a b c, Key a → Key b → Key c → before a b → before b c → before a c
  total : ∀ a b, Key a → Key b → before a b = false → before b a = false → a = b

/-- `Key` holds of every key, and each key comes before those after it. -/
def Ordered (Key : α → Prop) (before : α → α → Bool) (m : Tree α β) : Prop :=
  (∀ entry ∈ m.entries, Key entry.1) ∧
    m.entries.Pairwise fun a b => before a.1 b.1 = true

theorem ordered_empty (Key : α → Prop) (before : α → α → Bool) :
    (empty : Tree α β).Ordered Key before := by
  simp [Ordered, entries]

section Order
variable {Key : α → Prop} {before : α → α → Bool}

theorem Order.asymm (o : Order Key before) {a b : α} (ha : Key a) (hb : Key b)
    (h : before a b = true) : before b a = false := by
  cases h' : before b a with
  | false => rfl
  | true => have := o.trans a b a ha hb ha h h'; rw [o.irrefl a ha] at this; cases this

theorem ordered_node {l r : Tree α β} {k : α} {v : β} {h : Int} :
    (node l k v r h).Ordered Key before ↔
      l.Ordered Key before ∧ r.Ordered Key before ∧ Key k ∧
        (∀ e ∈ l.entries, before e.1 k = true) ∧ (∀ e ∈ r.entries, before k e.1 = true) ∧
        ∀ a ∈ l.entries, ∀ b ∈ r.entries, before a.1 b.1 = true := by
  simp only [Ordered, entries, List.mem_append, List.mem_cons, List.pairwise_append,
    List.pairwise_cons]
  constructor
  · rintro ⟨hk, hl, ⟨hkr, hr⟩, hc⟩
    exact ⟨⟨fun e he => hk e (.inl he), hl⟩, ⟨fun e he => hk e (.inr (.inr he)), hr⟩,
      hk (k, v) (.inr (.inl rfl)), fun e he => hc e he (k, v) (.inl rfl), hkr,
      fun a ha b hb => hc a ha b (.inr hb)⟩
  · rintro ⟨⟨hkl, hl⟩, ⟨hkr, hr⟩, hk, h1, h2, h3⟩
    refine ⟨?_, hl, ⟨h2, hr⟩, ?_⟩
    · rintro e (he | rfl | he)
      · exact hkl e he
      · exact hk
      · exact hkr e he
    · rintro a ha b (rfl | hb)
      · exact h1 a ha
      · exact h3 a ha b hb

/-- `get` finds exactly the entries the tree has. -/
theorem get_eq_some (o : Order Key before) {key : α} (hKey : Key key) {value : β} :
    ∀ {m : Tree α β}, m.Ordered Key before →
      (m.get before key = some value ↔ (key, value) ∈ m.entries)
  | empty, _ => by simp [get, entries]
  | node l k v r h, hm => by
    obtain ⟨hl, hr, hk, hlk, hkr, hlr⟩ := ordered_node.mp hm
    have ihl := get_eq_some o hKey (value := value) hl
    have ihr := get_eq_some o hKey (value := value) hr
    simp only [get, entries, List.mem_append, List.mem_cons, Prod.mk.injEq]
    split
    · rename_i lt
      rw [ihl]
      refine ⟨.inl, ?_⟩
      rintro (h | ⟨rfl, -⟩ | h)
      · exact h
      · rw [o.irrefl _ hk] at lt; cases lt
      · have := hkr _ h
        rw [o.asymm hKey hk lt] at this; cases this
    · split
      · rename_i lt
        rw [ihr]
        refine ⟨fun h => .inr (.inr h), ?_⟩
        rintro (h | ⟨rfl, -⟩ | h)
        · have := hlk _ h
          rw [o.asymm hk hKey lt] at this; cases this
        · rw [o.irrefl _ hk] at lt; cases lt
        · exact h
      · rename_i h1 h2
        have same := o.total key k hKey hk (by simpa using h1) (by simpa using h2)
        subst same
        refine ⟨fun h => .inr (.inl ⟨rfl, (Option.some.inj h).symm⟩), ?_⟩
        rintro (h | ⟨-, rfl⟩ | h)
        · have := hlk _ h; rw [o.irrefl _ hKey] at this; cases this
        · rfl
        · have := hkr _ h; rw [o.irrefl _ hKey] at this; cases this

/-- The entries after `put`: those before, without the key, and the new one. -/
theorem mem_put (o : Order Key before) {key : α} (hKey : Key key) {value : β} {entry : α × β} :
    ∀ {m : Tree α β}, m.Ordered Key before →
      (entry ∈ (m.put before key value).entries ↔
        entry = (key, value) ∨ entry ∈ m.entries ∧ entry.1 ≠ key)
  | empty, _ => by simp [put, entries]
  | node l k v r h, hm => by
    obtain ⟨hl, hr, hk, hlk, hkr, hlr⟩ := ordered_node.mp hm
    have ihl := mem_put o hKey (value := value) (entry := entry) hl
    have ihr := mem_put o hKey (value := value) (entry := entry) hr
    have notIn : ∀ {a : α}, Key a → before a a = true → False := fun ha h => by
      rw [o.irrefl _ ha] at h; cases h
    simp only [put]
    split
    · rename_i lt
      simp only [entries_balance, entries, List.mem_append, List.mem_cons, ihl]
      constructor
      · rintro ((h | h) | rfl | h)
        · exact .inl h
        · exact .inr ⟨.inl h.1, h.2⟩
        · exact .inr ⟨.inr (.inl rfl), fun e => notIn hKey (by cases e; exact lt)⟩
        · refine .inr ⟨.inr (.inr h), fun e => ?_⟩
          have := hkr _ h
          rw [e, o.asymm hKey hk lt] at this; cases this
      · rintro (h | ⟨h | h | h, hn⟩)
        · exact .inl (.inl h)
        · exact .inl (.inr ⟨h, hn⟩)
        · exact .inr (.inl h)
        · exact .inr (.inr h)
    · split
      · rename_i lt
        simp only [entries_balance, entries, List.mem_append, List.mem_cons, ihr]
        constructor
        · rintro (h | rfl | h | h)
          · refine .inr ⟨.inl h, fun e => ?_⟩
            have := hlk _ h
            rw [e, o.asymm hk hKey lt] at this; cases this
          · exact .inr ⟨.inr (.inl rfl), fun e => notIn hKey (by cases e; exact lt)⟩
          · exact .inl h
          · exact .inr ⟨.inr (.inr h.1), h.2⟩
        · rintro (h | ⟨h | h | h, hn⟩)
          · exact .inr (.inr (.inl h))
          · exact .inl h
          · exact .inr (.inl h)
          · exact .inr (.inr (.inr ⟨h, hn⟩))
      · rename_i h1 h2
        have same := o.total key k hKey hk (by simpa using h1) (by simpa using h2)
        subst same
        simp only [entries, List.mem_append, List.mem_cons]
        constructor
        · rintro (h | h | h)
          · exact .inr ⟨.inl h, fun e => notIn hKey (by simpa [e] using hlk _ h)⟩
          · exact .inl h
          · exact .inr ⟨.inr (.inr h), fun e => notIn hKey (by simpa [e] using hkr _ h)⟩
        · rintro (h | ⟨h | h | h, hn⟩)
          · exact .inr (.inl h)
          · exact .inl h
          · exact (hn (by rw [h])).elim
          · exact .inr (.inr h)

theorem ordered_put (o : Order Key before) {key : α} (hKey : Key key) {value : β} :
    ∀ {m : Tree α β}, m.Ordered Key before → (m.put before key value).Ordered Key before
  | empty, _ => by simp [put, Ordered, entries, hKey]
  | node l k v r h, hm => by
    obtain ⟨hl, hr, hk, hlk, hkr, hlr⟩ := ordered_node.mp hm
    have rebuilt : ∀ {a b : Tree α β}, (node a k v b h).Ordered Key before →
        (balance a k v b).Ordered Key before := fun ho => by
      simpa only [Ordered, entries_balance, entries] using ho
    simp only [put]
    split
    · rename_i lt
      refine rebuilt (ordered_node.mpr ⟨ordered_put o hKey hl, hr, hk, ?_, hkr, ?_⟩)
      · intro e he
        rcases (mem_put o hKey hl).mp he with rfl | ⟨he, -⟩
        · exact lt
        · exact hlk e he
      · intro e he b hb
        rcases (mem_put o hKey hl).mp he with rfl | ⟨he, -⟩
        · exact o.trans _ _ _ hKey hk (hr.1 b hb) lt (hkr b hb)
        · exact hlr e he b hb
    · split
      · rename_i lt
        refine rebuilt (ordered_node.mpr ⟨hl, ordered_put o hKey hr, hk, hlk, ?_, ?_⟩)
        · intro e he
          rcases (mem_put o hKey hr).mp he with rfl | ⟨he, -⟩
          · exact lt
          · exact hkr e he
        · intro a ha e he
          rcases (mem_put o hKey hr).mp he with rfl | ⟨he, -⟩
          · exact o.trans _ _ _ (hl.1 a ha) hk hKey (hlk a ha) lt
          · exact hlr a ha e he
      · exact ordered_node.mpr ⟨hl, hr, hk, hlk, hkr, hlr⟩

/-- **`put` sets one key.** Looking up the key gives the new value, and looking up
any other gives what it gave before. -/
theorem get_put [DecidableEq α] (o : Order Key before) {key other : α} (hKey : Key key)
    (hOther : Key other) {value : β} {m : Tree α β} (h : m.Ordered Key before) :
    (m.put before key value).get before other =
      if other = key then some value else m.get before other := by
  refine Option.ext fun found => ?_
  rw [get_eq_some o hOther (ordered_put o hKey h), mem_put o hKey h]
  split
  · rename_i same; subst same
    simp [eq_comm]
  · rename_i different
    rw [get_eq_some o hOther h]
    simp [different]

end Order
end Tree
end Firth.MapModel

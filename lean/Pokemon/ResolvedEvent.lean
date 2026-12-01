import Pokemon.Eval

/-! Compilation of hand events over sets of printing rows. Physical semantics
inspect only the printing ID of each distinct copy. Compilation instead finds
each selector's column in the checker request and builds an indexed predicate. -/

namespace Pokemon.Resolved

open Pokemon.Eval

deriving instance DecidableEq for Pokemon.Eval.Event

/-- A resolved source filter. Several rows may carry one card name and the
same row may belong to several filters. -/
structure Selector where
  label : String
  rows : Finset ℕ

abbrev Hand := Finset (Physical.Label ℕ)

/-- Read a selector directly on physical cards. -/
def Selector.count (s : Selector) (hand : Hand) : ℕ :=
  (hand.filter fun card => card.1 ∈ s.rows).card

/-- Find the named column and check its flags against the independently
resolved row set on every printing with physical copies. -/
def Selector.column (req : Request m) (labels : Fin m → String) (s : Selector) : Option (Fin m) :=
  (List.finRange m).find? fun a => decide (labels a = s.label ∧
    ∀ row ∈ req.printings, 0 < req.quantity row → req.flags row a = decide (row ∈ s.rows))

private theorem Selector.column_count (req : Request m) (labels : Fin m → String)
    (s : Selector) {a : Fin m} (found : s.column req labels = some a)
    (hand : Hand) (valid : hand ⊆ req.deck) :
    labeledTotals req.classOf hand a = s.count hand := by
  unfold column at found
  have checked := List.find?_some found
  simp only [decide_eq_true_eq] at checked
  unfold labeledTotals Selector.count
  congr 1
  apply Finset.filter_congr
  intro ⟨row, copy⟩ hc
  obtain ⟨mem, lt⟩ := Physical.mem_cards.mp (valid hc)
  change req.flags row a = true ↔ row ∈ s.rows
  rw [checked.2 row mem (Nat.zero_lt_of_lt lt), decide_eq_true_eq]

/-- A source event keeps the selector itself at each leaf. In particular,
occurrence is still a source operator before lowering to a threshold of one. -/
inductive HandEvent where
  | truth
  | falsity
  | inHand (s : Selector)
  | atLeast (k : ℕ) (s : Selector)
  | atMost (k : ℕ) (s : Selector)
  | exactly (k : ℕ) (s : Selector)
  | and (left right : HandEvent)
  | or (left right : HandEvent)
  | not (e : HandEvent)

namespace HandEvent

/-- All leaves inspect the same hand. Matching a Hammer at one leaf never
consumes that physical card or removes it from the Item count. -/
def holds (hand : Hand) : HandEvent → Bool
  | .truth => true
  | .falsity => false
  | .inHand s => decide (0 < s.count hand)
  | .atLeast k s => decide (k ≤ s.count hand)
  | .atMost k s => decide (s.count hand ≤ k)
  | .exactly k s => decide (s.count hand = k)
  | .and p q => p.holds hand && q.holds hand
  | .or p q => p.holds hand || q.holds hand
  | .not p => !p.holds hand

/-- Preserve the DSL's zero-, one-, and many-operand conjunctions. -/
def allOf : List HandEvent → HandEvent
  | [] => .truth
  | p :: ps => ps.foldl .and p

/-- Preserve the DSL's zero-, one-, and many-operand disjunctions. -/
def anyOf : List HandEvent → HandEvent
  | [] => .falsity
  | p :: ps => ps.foldl .or p

private theorem fold_and (hand : Hand) (p : HandEvent) (ps : List HandEvent) :
    (ps.foldl .and p).holds hand = (p.holds hand && ps.all (holds hand)) := by
  induction ps generalizing p with
  | nil => simp
  | cons q ps ih => simp [ih, holds, Bool.and_assoc]

private theorem fold_or (hand : Hand) (p : HandEvent) (ps : List HandEvent) :
    (ps.foldl .or p).holds hand = (p.holds hand || ps.any (holds hand)) := by
  induction ps generalizing p with
  | nil => simp
  | cons q ps ih => simp [ih, holds, Bool.or_assoc]

theorem holds_allOf (hand : Hand) (ps : List HandEvent) :
    (allOf ps).holds hand = ps.all (holds hand) := by
  cases ps <;> simp [allOf, holds, fold_and]

theorem holds_anyOf (hand : Hand) (ps : List HandEvent) :
    (anyOf ps).holds hand = ps.any (holds hand) := by
  cases ps <;> simp [anyOf, holds, fold_or]

/-- Compile to the checker's event language, failing if any source selector
has no matching column. Multiple occurrences may share the same column. -/
def compile (req : Request m) (labels : Fin m → String) : HandEvent → Option (Event m)
  | .truth => some .truth
  | .falsity => some .falsity
  | .inHand s => (s.column req labels).map Event.inHand
  | .atLeast k s => (s.column req labels).map (.atLeast k)
  | .atMost k s => (s.column req labels).map (.atMost k)
  | .exactly k s => (s.column req labels).map (.exactly k)
  | .and p q => (compile req labels p).bind fun e => (compile req labels q).map (.and e)
  | .or p q => (compile req labels p).bind fun e => (compile req labels q).map (.or e)
  | .not p => (compile req labels p).map .not

/-- Successful compilation preserves the truth of every event on each hand
of distinct physical cards drawn from the supplied deck. -/
theorem compile_labeled_sound (req : Request m) (labels : Fin m → String)
    (source : HandEvent) (compiled : Event m) (ok : source.compile req labels = some compiled)
    (hand : Hand) (valid : hand ⊆ req.deck) :
    compiled.eval (labeledTotals req.classOf hand) = source.holds hand := by
  induction source generalizing compiled with
  | truth | falsity =>
    simp only [compile, Option.some.injEq] at ok
    subst compiled
    rfl
  | inHand s | atLeast _ s | atMost _ s | exactly _ s =>
    obtain ⟨a, ha, rfl⟩ := Option.map_eq_some_iff.mp ok
    simp only [Event.inHand, Event.eval, holds, s.column_count req labels ha hand valid,
      Nat.succ_le_iff]
  | and p q hp hq | or p q hp hq =>
    obtain ⟨left, hl, rest⟩ := Option.bind_eq_some_iff.mp ok
    obtain ⟨right, hr, rfl⟩ := Option.map_eq_some_iff.mp rest
    simp only [Event.eval, holds, hp _ hl, hq _ hr]
  | not p hp =>
    obtain ⟨e, he, rfl⟩ := Option.map_eq_some_iff.mp ok
    simp only [Event.eval, holds, hp _ he]

/-- On any valid physical hand, evaluating the compiled predicate on its
signature-group counts agrees with independently interpreting the source. -/
theorem compile_grouped_sound (req : Request m) (labels : Fin m → String)
    (source : HandEvent) (compiled : Event m) (ok : source.compile req labels = some compiled)
    (hand : Hand) (valid : hand ⊆ req.deck) :
    compiled.eval (groupedTotals req.keys id (Group.countVector req.keys req.classOf hand)) =
      source.holds hand := by
  rw [groupedTotals_countVector req.keys req.classOf id req.classOf hand
    (fun c hc => req.cover c (valid hc)) (fun _ _ => rfl)]
  exact compile_labeled_sound req labels source compiled ok hand valid

/-- A valid draw returns the fraction of distinct physical hands that satisfy
the resolved source event. Both sets here use the uniform, unordered sample. -/
theorem run_draw_sound (req : Request m) (labels : Fin m → String) (source : HandEvent)
    (ok : source.compile req labels = some req.event) (k : ℕ)
    (obs : req.observation = .draw k) (fits : k ≤ req.size) :
    run req = .ok (((req.deck.powersetCard k).filter (fun h => source.holds h)).card /
      ((req.deck.powersetCard k).card : ℚ)) := by
  rw [Eval.run_draw_sound req k obs fits]
  have accepted : labeledHands req.deck req.classOf k req.event.eval =
      (req.deck.powersetCard k).filter (fun h => source.holds h) := by
    apply Finset.filter_congr
    intro hand hh
    rw [compile_labeled_sound req labels source req.event ok hand (Finset.mem_powersetCard.mp hh).1]
  simp only [labeledCount, accepted, Finset.card_powersetCard, req.card_deck]

end HandEvent
end Pokemon.Resolved

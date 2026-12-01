import Pokemon.Physical
import Mathlib.Data.Fintype.Pi
import Mathlib.Data.Rat.Defs

/-! The resolved inputs to the opening evaluator. A flag is a fact about a
printing. It can be true for any number of selectors independently. -/

namespace Pokemon.Eval

inductive Event (m : ℕ) where
  | truth
  | falsity
  | atLeast (threshold : ℕ) (atom : Fin m)
  | atMost (threshold : ℕ) (atom : Fin m)
  | exactly (threshold : ℕ) (atom : Fin m)
  | and (left right : Event m)
  | or (left right : Event m)
  | not (event : Event m)

/-- An occurrence query is the threshold one. -/
def Event.inHand (atom : Fin m) : Event m := .atLeast 1 atom

def Event.eval (event : Event m) (count : Fin m → ℕ) : Bool :=
  match event with
  | .truth => true
  | .falsity => false
  | .atLeast k a => decide (k ≤ count a)
  | .atMost k a => decide (count a ≤ k)
  | .exactly k a => decide (count a = k)
  | .and p q => p.eval count && q.eval count
  | .or p q => p.eval count || q.eval count
  | .not p => !p.eval count

inductive Observation (m : ℕ) where
  | rawSeven
  | draw (k : ℕ)
  | keptSeven (basic : Fin m)

def Observation.size : Observation m → ℕ
  | .rawSeven | .keptSeven _ => 7
  | .draw k => k

/-- The Basic selector is supplied alongside the event selectors. -/
def Observation.accepts (obs : Observation m) (count : Fin m → ℕ) : Bool :=
  match obs with
  | .keptSeven a => decide (0 < count a)
  | _ => true

inductive Result where
  | ok (probability : ℚ)
  | oversizedDraw
  | zeroKeptMass
  | zeroConditionedMass
  deriving DecidableEq, Repr

abbrev Signature (m : ℕ) := Fin m → Bool

structure Request (m : ℕ) where
  printings : Finset ℕ
  quantity : ℕ → ℕ
  flags : ℕ → Signature m
  event : Event m
  observation : Observation m

def Request.deck (req : Request m) : Finset (Physical.Label ℕ) :=
  Physical.cards req.printings req.quantity

def Request.size (req : Request m) : ℕ := ∑ p ∈ req.printings, req.quantity p

@[simp] theorem Request.card_deck (req : Request m) : req.deck.card = req.size :=
  Physical.card_cards _ _

def Request.classOf (req : Request m) (card : Physical.Label ℕ) : Signature m :=
  req.flags card.1

/-- Only signatures of printings with copies in the deck enter the walk. -/
def Request.keys (req : Request m) : Finset (Signature m) :=
  (req.printings.filter fun p => 0 < req.quantity p).image req.flags

theorem Request.cover (req : Request m) : ∀ card ∈ req.deck, req.classOf card ∈ req.keys := by
  intro ⟨p, i⟩ hc
  have ⟨hp, hi⟩ := Physical.mem_cards.mp hc
  exact Finset.mem_image.mpr ⟨p, Finset.mem_filter.mpr ⟨hp, Nat.zero_lt_of_lt hi⟩, rfl⟩

/-- Compute a class size from printing quantities, without constructing physical labels. -/
def Request.classSize (req : Request m) (key : Signature m) : ℕ :=
  ∑ p ∈ req.printings.filter (fun p => req.flags p = key), req.quantity p

theorem Request.card_class (req : Request m) (key : Signature m) :
    (req.deck.filter fun card => req.classOf card = key).card = req.classSize key :=
  Physical.card_filter_cards _ _ (fun p => req.flags p = key)

end Pokemon.Eval

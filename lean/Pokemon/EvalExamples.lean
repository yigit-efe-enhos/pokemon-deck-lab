import Pokemon.Eval
import Pokemon.Riley

/-! Executable requests and exact, kernel-checked regressions for the opening evaluator. -/

namespace Pokemon.Eval.Examples

-- Numeric printing IDs are positions in this array. Quantities and Basic tags
-- come from the same transcribed rows used by the labeled-hand Riley examples.
private def rileyNames : Array String :=
  #["asc_142", "asc_16", "asc_196", "mee_10", "mee_13", "mee_15",
    "meg_114", "meg_119", "meg_127", "meg_131", "por_62", "por_71",
    "por_76", "por_81", "por_84", "scr_133", "tef_128", "tef_129",
    "tef_144", "twm_128", "twm_129", "twm_130", "twm_165", "twm_95"]

private def rileyPrinting (id : Nat) : String := rileyNames[id]?.getD ""

private def rileyIds : Finset Nat := Finset.range rileyNames.size

example : rileyIds.card = (rileyIds.image rileyPrinting).card ∧
    rileyIds.image rileyPrinting = Pokemon.Riley.rows.image Pokemon.Riley.Row.printing := by
  decide

private def rileyRowsFor (id : Nat) : Finset Pokemon.Riley.Row :=
  Pokemon.Riley.rows.filter fun row => row.printing = rileyPrinting id

private def rileyRequest (target : String) (event : Event 2) (observation : Observation 2)
    (firstMatch : Bool := false) : Request 2 where
  printings := rileyIds
  quantity id := ∑ row ∈ rileyRowsFor id, row.quantity
  flags id atom :=
    let targetMatched := rileyPrinting id == target
    if atom = 0 then
      targetMatched
    else
      let basic := decide (0 < ((rileyRowsFor id).filter fun row => row.basic = true).card)
      basic && !(firstMatch && targetMatched)
  event := event
  observation := observation

def budewRaw : Request 2 := rileyRequest "asc_16" (.inHand 0) .rawSeven
def budewKept : Request 2 := rileyRequest "asc_16" (.inHand 0) (.keptSeven 1)
def lillieRaw : Request 2 := rileyRequest "meg_119" (.inHand 0) .rawSeven
def lillieKept : Request 2 := rileyRequest "meg_119" (.inHand 0) (.keptSeven 1)

private def overlapEvent : Event 2 := .and (.inHand 0) (.atLeast 2 1)

def budewOverlap : Request 2 := rileyRequest "asc_16" overlapEvent .rawSeven

/-- A counterfactual input in which the first matching flag masks later flags. -/
def budewFirstMatch : Request 2 := rileyRequest "asc_16" overlapEvent .rawSeven true

example : budewOverlap.classSize (fun _ => true) = 2 := by
  decide +kernel

example : budewOverlap.classSize (fun atom => atom == 1) = 9 := by
  decide +kernel

example : budewOverlap.classSize (fun _ => false) = 49 := by
  decide +kernel

theorem budew_raw : run budewRaw = .ok (196 / 885) := by decide +kernel
theorem budew_kept : run budewKept = .ok (80997 / 284381) := by decide +kernel
theorem lillie_raw : run lillieRaw = .ok (38962 / 97527) := by decide +kernel
theorem lillie_kept : run lillieKept = .ok (861883 / 2275048) := by decide +kernel

theorem budew_overlap : run budewOverlap = .ok (43610 / 292581) := by decide +kernel
theorem budew_first_match : run budewFirstMatch = .ok (2744 / 54549) := by decide +kernel

-- Counts of A-only, B-only, both, and neither are respectively 2, 3, 1, and 6.
private def partialOverlap (event : Event 2) (observation : Observation 2) : Request 2 where
  printings := {0, 1, 2, 3}
  quantity id :=
    match id with
    | 0 => 2
    | 1 => 3
    | 2 => 1
    | _ => 6
  flags id atom :=
    id == 2 || (id == 0 && atom == 0) || (id == 1 && atom == 1)
  event := event
  observation := observation

def partialOverlapDraw : Request 2 :=
  partialOverlap (.and (.inHand 0) (.inHand 1)) (.draw 2)

def partialOverlapKept : Request 2 := partialOverlap (.inHand 0) (.keptSeven 1)

-- 66 draws of size two, of which 66 - 36 - 28 + 15 = 17 hit both selectors.
theorem partial_overlap_draw : run partialOverlapDraw = .ok (17 / 66) := by decide +kernel

-- 784 hands of size seven hit B. Of these, 784 - 36 = 748 also hit A.
theorem partial_overlap_kept : run partialOverlapKept = .ok (187 / 196) := by decide +kernel

example : run (partialOverlap (.and (.atLeast 0 0) (.atMost 0 1)) (.draw 0)) = .ok 1 := by
  decide +kernel

example : run (partialOverlap (.or .falsity (.not (.exactly 0 0))) (.draw 0)) = .ok 0 := by
  decide +kernel

example : run (partialOverlap (.and (.exactly 3 0) (.exactly 4 1)) (.draw 12)) = .ok 1 := by
  decide +kernel

example : run (partialOverlap (.atLeast 3 0) (.draw 2)) = .ok 0 := by
  decide +kernel

example : run (partialOverlap (.exactly 4 0) (.draw 5)) = .ok 0 := by
  decide +kernel

example : run (partialOverlap (.or (.inHand 0) (.inHand 1)) (.draw 2)) = .ok (17 / 22) := by
  decide +kernel

example : run ({ partialOverlap .truth (.draw 0) with printings := ∅ }) = .ok 1 := by
  decide +kernel

example : run (partialOverlap .truth (.draw 13)) = .oversizedDraw := by
  decide +kernel

example : run ({ partialOverlap .truth .rawSeven with printings := {0, 1} }) = .oversizedDraw := by
  decide +kernel

example : run ({ partialOverlap .truth (.keptSeven 1) with flags := fun _ _ => false }) =
    .zeroKeptMass := by
  decide +kernel

end Pokemon.Eval.Examples

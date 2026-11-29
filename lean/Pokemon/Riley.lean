import Pokemon.Opening
import Pokemon.Physical
import Mathlib.Tactic.NormNum

/-! The 24 printing rows of `data/riley.txt`, with Basic Pokémon tags read from
the Standard catalog at 9906f5a. The four odds below are checked for the labeled
hands of this list. The transcription and the tags are data inputs. -/

namespace Pokemon.Riley

open Pokemon.Physical

structure Row where
  printing : String
  quantity : ℕ
  basic : Bool
  deriving DecidableEq

def rows : Finset Row :=
  {⟨"asc_142", 1, true⟩, ⟨"asc_16", 2, true⟩, ⟨"asc_196", 3, false⟩,
   ⟨"mee_10", 3, false⟩, ⟨"mee_13", 3, false⟩, ⟨"mee_15", 3, false⟩,
   ⟨"meg_114", 3, false⟩, ⟨"meg_119", 4, false⟩, ⟨"meg_127", 2, false⟩,
   ⟨"meg_131", 3, false⟩, ⟨"por_62", 1, true⟩, ⟨"por_71", 4, false⟩,
   ⟨"por_76", 1, false⟩, ⟨"por_81", 4, false⟩, ⟨"por_84", 1, false⟩,
   ⟨"scr_133", 2, false⟩, ⟨"tef_128", 1, true⟩, ⟨"tef_129", 1, false⟩,
   ⟨"tef_144", 4, false⟩, ⟨"twm_128", 4, true⟩, ⟨"twm_129", 4, false⟩,
   ⟨"twm_130", 3, false⟩, ⟨"twm_165", 1, false⟩, ⟨"twm_95", 2, true⟩}

/-- Each row names a distinct printing. Its quantity determines its physical labels. -/
theorem distinct_printings : (rows.image Row.printing).card = rows.card := by decide

def deck : Finset (Label Row) := cards rows Row.quantity
def basics : Finset (Label Row) := deck.filter (fun c => c.1.basic = true)
def budew : Finset (Label Row) := deck.filter (fun c => c.1.printing = "asc_16")
def lillie : Finset (Label Row) := deck.filter (fun c => c.1.printing = "meg_119")

theorem deck_count : deck.card = 60 := by
  rw [deck, card_cards]
  decide

theorem basic_count : basics.card = 11 := by
  rw [basics, deck, card_filter_cards rows Row.quantity (fun row => row.basic = true)]
  decide

theorem budew_count : budew.card = 2 := by
  rw [budew, deck, card_filter_cards rows Row.quantity (fun row => row.printing = "asc_16")]
  decide

theorem lillie_count : lillie.card = 4 := by
  rw [lillie, deck, card_filter_cards rows Row.quantity (fun row => row.printing = "meg_119")]
  decide

private theorem basics_in_deck : basics ⊆ deck := Finset.filter_subset _ _
private theorem budew_in_deck : budew ⊆ deck := Finset.filter_subset _ _
private theorem lillie_in_deck : lillie ⊆ deck := Finset.filter_subset _ _
private theorem budew_is_basic : budew ⊆ basics := by decide
private theorem lillie_not_basic : Disjoint lillie basics := by decide

theorem budew_raw_seven : Opening.rawProb deck budew 7 = 196 / 885 := by
  rw [Opening.rawProb_formula budew_in_deck, deck_count, budew_count]
  norm_num [Nat.choose_eq_descFactorial_div_factorial, Nat.descFactorial_succ, Nat.factorial_succ]

theorem budew_kept_seven : Opening.keptProb deck budew basics 7 = some (80997 / 284381) := by
  rw [Opening.keptProb_subset_formula basics_in_deck budew_is_basic,
    deck_count, budew_count, basic_count]
  norm_num [Nat.choose_eq_descFactorial_div_factorial, Nat.descFactorial_succ, Nat.factorial_succ]

theorem lillie_raw_seven : Opening.rawProb deck lillie 7 = 38962 / 97527 := by
  rw [Opening.rawProb_formula lillie_in_deck, deck_count, lillie_count]
  norm_num [Nat.choose_eq_descFactorial_div_factorial, Nat.descFactorial_succ, Nat.factorial_succ]

theorem lillie_kept_seven : Opening.keptProb deck lillie basics 7 = some (861883 / 2275048) := by
  rw [Opening.keptProb_disjoint_formula lillie_in_deck basics_in_deck lillie_not_basic,
    deck_count, lillie_count, basic_count]
  norm_num [Nat.choose_eq_descFactorial_div_factorial, Nat.descFactorial_succ, Nat.factorial_succ]

end Pokemon.Riley

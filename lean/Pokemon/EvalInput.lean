import Lean.Data.Json
import Pokemon.Request

/-! Standalone JSON input for the proof executable. The theorem starts after
this parser, at the typed request. Each array row supplies a distinct printing. -/

namespace Pokemon.EvalInput

open Lean Pokemon.Eval

private def atom (m : Nat) (j : Json) : Except String (Fin m) := do
  let i ← j.getNat?
  if h : i < m then pure ⟨i, h⟩
  else throw s!"selector index {i} is out of bounds for {m} selectors"

private def parseEvent (m : Nat) : Nat → Json → Except String (Event m)
  | 0, _ => .error "event nesting exceeds 256"
  | fuel + 1, j => do
    let op ← (← j.getObjVal? "op").getStr?
    match op with
    | "true" => pure .truth
    | "false" => pure .falsity
    | "in_hand" => return .inHand (← atom m (← j.getObjVal? "atom"))
    | "atLeast" | "atMost" | "exactly" =>
      let k ← (← j.getObjVal? "k").getNat?
      let a ← atom m (← j.getObjVal? "atom")
      if op == "atLeast" then pure (.atLeast k a)
      else if op == "atMost" then pure (.atMost k a)
      else pure (.exactly k a)
    | "and" | "or" =>
      let args ← (← j.getObjVal? "args").getArr?
      let events ← args.toList.mapM (parseEvent m fuel)
      match events with
      | [] => throw s!"{op} requires at least one operand"
      | first :: rest =>
        pure (rest.foldl (if op == "and" then Event.and else Event.or) first)
    | "not" => return .not (← parseEvent m fuel (← j.getObjVal? "event"))
    | _ => throw s!"unknown event operator {op}"

private def parseObservation (m : Nat) (j : Json) : Except String (Observation m) := do
  let k ← (← j.getObjVal? "kind").getStr?
  match k with
  | "raw_seven" => pure .rawSeven
  | "draw" => return .draw (← (← j.getObjVal? "k").getNat?)
  | "kept_seven" => return .keptSeven (← atom m (← j.getObjVal? "basic"))
  | _ => throw s!"unknown observation {k}"

private def parsePrinting (m : Nat) (j : Json) : Except String (Nat × Array Bool) := do
  let q ← (← j.getObjVal? "qty").getNat?
  let flags ← (← j.getObjVal? "flags").getStr?
  let bits := flags.toList.toArray
  unless bits.size == m do
    throw s!"expected {m} selector flags, got {bits.size}"
  unless bits.all (fun b => b == '0' || b == '1') do
    throw "selector flags must contain only 0 and 1"
  return (q, bits.map (· == '1'))

/-- Parse one JSON request. Selector labels, if meaningful to the caller, are opaque here. -/
def parse (input : String) : Except String (Σ m, Request m) := do
  let j ← Json.parse input
  let atoms ← (← j.getObjVal? "atoms").getArr?
  let m := atoms.size
  let rows ← (← (← j.getObjVal? "printings").getArr?).mapM (parsePrinting m)
  let obs ← parseObservation m (← j.getObjVal? "observation")
  let event ← parseEvent m 256 (← j.getObjVal? "event")
  return ⟨m, {
    printings := Finset.range rows.size
    quantity := fun i => (rows[i]?.getD (0, #[])).1
    flags := fun i atom => (rows[i]?.getD (0, #[])).2[atom.val]?.getD false
    event := event
    observation := obs }⟩

end Pokemon.EvalInput

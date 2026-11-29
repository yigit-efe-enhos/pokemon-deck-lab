import Lean.Data.Json
import Pokemon.Request

/-! JSON input for the proof executable. The theorem starts at the typed request.
For the workspace protocol, the reply serializes that request together with the
decoded names and printing IDs. -/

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

private def requestOfRows (m : Nat) (rows : Array (Nat × Array Bool))
    (obs : Observation m) (event : Event m) : Request m where
  printings := Finset.range rows.size
  quantity := fun i => (rows[i]?.getD (0, #[])).1
  flags := fun i atom => (rows[i]?.getD (0, #[])).2[atom.val]?.getD false
  event := event
  observation := obs

/-- Parse one standalone JSON request. Selector labels are opaque here. -/
def parse (input : String) : Except String (Σ m, Request m) := do
  let j ← Json.parse input
  let atoms ← (← j.getObjVal? "atoms").getArr?
  let m := atoms.size
  let rows ← (← (← j.getObjVal? "printings").getArr?).mapM (parsePrinting m)
  let obs ← parseObservation m (← j.getObjVal? "observation")
  let event ← parseEvent m 256 (← j.getObjVal? "event")
  return ⟨m, requestOfRows m rows obs event⟩

/-- Names and printing IDs retain the order of the workspace request. Selector
labels are metadata. Repeated labels can still identify distinct indices. -/
structure WorkspaceRequest where
  atoms : Array String
  printingIds : Array String
  request : Request atoms.size
  printingRange : request.printings = Finset.range printingIds.size

/-- The workspace boundary supplies a string label for every selector and a
distinct printing ID for each row. The evaluator indexes them by ordinal. -/
def parseWorkspace (input : String) : Except String WorkspaceRequest := do
  let j ← Json.parse input
  let atoms ← (← (← j.getObjVal? "atoms").getArr?).mapM Json.getStr?
  let m := atoms.size
  let rows ← (← (← j.getObjVal? "printings").getArr?).mapM fun row => do
    let id ← (← row.getObjVal? "id").getStr?
    let counts ← parsePrinting m row
    return (id, counts)
  let ids := rows.map Prod.fst
  unless ids.toList.eraseDups.length == ids.size do
    throw "printing IDs must be distinct"
  let obs ← parseObservation m (← j.getObjVal? "observation")
  let event ← parseEvent m (input.length + 1) (← j.getObjVal? "event")
  return ⟨atoms, ids, requestOfRows m (rows.map Prod.snd) obs event,
    by simp [requestOfRows, ids]⟩

private def eventObject (op : String) (fields : List (String × Json) := []) : Json :=
  Json.mkObj (("op", toJson op) :: fields)

private def thresholdJson (op : String) (threshold : Nat) (atom : Fin m) : Json :=
  eventObject op [("k", toJson threshold), ("atom", toJson atom.val)]

private def eventJson : Event m → Json
  | .truth => eventObject "true"
  | .falsity => eventObject "false"
  | .atLeast k a => thresholdJson "atLeast" k a
  | .atMost k a => thresholdJson "atMost" k a
  | .exactly k a => thresholdJson "exactly" k a
  | .and left right => eventObject "and" [("args", Json.arr #[eventJson left, eventJson right])]
  | .or left right => eventObject "or" [("args", Json.arr #[eventJson left, eventJson right])]
  | .not event => eventObject "not" [("event", eventJson event)]

private def observationJson : Observation m → Json
  | .rawSeven => Json.mkObj [("kind", toJson "raw_seven")]
  | .draw k => Json.mkObj [("kind", toJson "draw"), ("k", toJson k)]
  | .keptSeven basic => Json.mkObj [("kind", toJson "kept_seven"), ("basic", toJson basic.val)]

private def resultJson : Result → Json
  | .ok probability => Json.mkObj [
    ("status", toJson "ok"), ("num", toJson (toString probability.num)),
    ("den", toJson (toString probability.den))]
  | .oversizedDraw => Json.mkObj [("status", toJson "oversizedDraw")]
  | .zeroKeptMass => Json.mkObj [("status", toJson "zeroKeptMass")]

/-- Reconstruct the wire request from the interpreted data, including the binary
tree resulting from parsing any left-associated operators. -/
def WorkspaceRequest.requestJson (decoded : WorkspaceRequest) : Json :=
  let req := decoded.request
  let rows := decoded.printingIds.mapIdx fun i name =>
    let flags := String.ofList (List.ofFn fun atom : Fin decoded.atoms.size =>
      if req.flags i atom then '1' else '0')
    Json.mkObj [("id", toJson name), ("qty", toJson (req.quantity i)), ("flags", toJson flags)]
  Json.mkObj [("atoms", toJson decoded.atoms), ("printings", Json.arr rows),
    ("observation", observationJson req.observation), ("event", eventJson req.event)]

def WorkspaceRequest.response (decoded : WorkspaceRequest) (result : Result) : Json :=
  Json.mkObj [("protocol", toJson (1 : Nat)), ("request", decoded.requestJson),
    ("result", resultJson result)]

end Pokemon.EvalInput

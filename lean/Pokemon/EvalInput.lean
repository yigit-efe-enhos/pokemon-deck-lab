import Lean.Data.Json
import Pokemon.Prize
import Pokemon.PrizeCondition
import Pokemon.HandSourceInput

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

/-- The constructor records the evaluator selected for this workspace request. -/
inductive WorkspaceQuery (m : Nat) where
  | opening (observation : Observation m) (event : Event m)
  | prizes (basic : Fin m) (handEvent : Option (Event m)) (prizeEvent : Event m)

abbrev PrintingRows := Array (String × Nat × Array Bool)

def WorkspaceQuery.Source (atoms : Array String) (rows : PrintingRows) :
    WorkspaceQuery atoms.size → Type
  | .opening obs event =>
    HandSource.Checked (requestOfRows atoms.size (rows.map Prod.snd) obs event) (fun a => atoms[a])
  | .prizes .. => Unit

/-- Selector names and printing identifiers stay attached to their ordinal
indices when the evaluator echoes the interpreted request. -/
structure WorkspaceRequest where
  atoms : Array String
  rows : PrintingRows
  query : WorkspaceQuery atoms.size
  source : query.Source atoms rows

def WorkspaceRequest.request (decoded : WorkspaceRequest) : Request decoded.atoms.size :=
  let make := requestOfRows decoded.atoms.size (decoded.rows.map Prod.snd)
  match decoded.query with
  | .opening obs event => make obs event
  | .prizes basic _ prizeEvent => make (.keptSeven basic) prizeEvent

/-- Dispatch the decoded request to the evaluator used in the JSON response. -/
def WorkspaceRequest.evaluate (decoded : WorkspaceRequest) : Result :=
  match decoded.query with
  | .opening _ _ => run decoded.request
  | .prizes basic none prizeEvent => Pokemon.Prize.runEvent decoded.request basic prizeEvent
  | .prizes basic (some handEvent) prizeEvent =>
    Pokemon.Prize.runConditioned decoded.request basic handEvent prizeEvent

/-- Interpret each workspace observation by sampling distinct physical copies. -/
def WorkspaceRequest.spec (decoded : WorkspaceRequest) : Result :=
  let req := decoded.request
  let holds := fun (event : Event decoded.atoms.size) cards => event.eval (labeledTotals req.classOf cards)
  match decoded.query with
  | .opening _ _ => Pokemon.Eval.spec req
  | .prizes basic none event =>
    Pokemon.Prize.experiment req.deck (fun c => req.classOf c basic) (holds event)
  | .prizes basic (some handEvent) event =>
    Pokemon.Prize.conditionedExperiment req.deck (fun c => req.classOf c basic)
      (holds handEvent) (holds event)

/-- The computation returned by the checker agrees with the physical experiment
for every typed workspace request, including an impossible observation. -/
theorem WorkspaceRequest.evaluate_sound (decoded : WorkspaceRequest) :
    decoded.evaluate = decoded.spec := by
  cases h : decoded.query with
  | opening obs event =>
    simpa only [evaluate, spec, h] using Pokemon.Eval.run_eq_spec decoded.request
  | prizes basic handEvent prizeEvent =>
    cases handEvent with
    | none => simpa only [evaluate, spec, h] using Pokemon.Prize.runEvent_sound decoded.request basic prizeEvent
    | some handEvent => simpa only [evaluate, spec, h] using
        Pokemon.Prize.runConditioned_sound decoded.request basic handEvent prizeEvent

/-- Recover the resolved source event whose compilation evidence the dispatcher carries. -/
def WorkspaceRequest.resolvedHand? : WorkspaceRequest → Option Resolved.HandEvent
  | decoded@⟨_, _, .opening _ _, source⟩ => some (source.tree.resolve decoded.request source.catalog)
  | ⟨_, _, .prizes .., _⟩ => none

/-- The exact workspace draw counts the distinct physical hands satisfying
the resolved source event, divided by the number of possible hands. -/
theorem WorkspaceRequest.evaluate_sourceDraw_sound (decoded : WorkspaceRequest)
    (k : Nat) (event : Event decoded.atoms.size) (source : Resolved.HandEvent)
    (draw : decoded.query = .opening (.draw k) event)
    (resolved : decoded.resolvedHand? = some source) (fits : k ≤ decoded.request.size) :
    decoded.evaluate = .ok (((decoded.request.deck.powersetCard k).filter (fun h => source.holds h)).card /
      ((decoded.request.deck.powersetCard k).card : ℚ)) := by
  obtain ⟨atoms, rows, q, evidence⟩ := decoded
  change Event atoms.size at event
  change q = .opening (.draw k) event at draw
  subst q
  simp only [resolvedHand?, Option.some.injEq] at resolved
  subst source
  exact Resolved.HandEvent.run_draw_sound _ _ _ evidence.agrees k rfl fits

/-- For any resolved event on the Prizes, dispatch returns the probability
in the independent physical experiment after keeping a Basic-containing hand. -/
theorem WorkspaceRequest.evaluate_prizeEvent_sound (decoded : WorkspaceRequest)
    (basic : Fin decoded.atoms.size) (event : Event decoded.atoms.size)
    (h : decoded.query = .prizes basic none event) :
    decoded.evaluate = Pokemon.Prize.experiment decoded.request.deck
      (fun card => decoded.request.classOf card basic)
      (fun prizes => event.eval (labeledTotals decoded.request.classOf prizes)) := by
  simpa only [spec, h] using decoded.evaluate_sound

/-- The optional observation restricts the uniformly sampled kept hands
before the reference experiment samples six cards from each remainder. -/
theorem WorkspaceRequest.evaluate_prizeConditioned_sound (decoded : WorkspaceRequest)
    (basic : Fin decoded.atoms.size) (handEvent prizeEvent : Event decoded.atoms.size)
    (h : decoded.query = .prizes basic (some handEvent) prizeEvent) :
    decoded.evaluate = Pokemon.Prize.conditionedExperiment decoded.request.deck
      (fun card => decoded.request.classOf card basic)
      (fun hand => handEvent.eval (labeledTotals decoded.request.classOf hand))
      (fun prizes => prizeEvent.eval (labeledTotals decoded.request.classOf prizes)) := by
  simpa only [spec, h] using decoded.evaluate_sound

/-- When a Prize request decodes to an exact count, the result returned by
workspace dispatch has the physical, hand-first probability for that deck. -/
theorem WorkspaceRequest.evaluate_prizeExact_sound (decoded : WorkspaceRequest)
    (basic : Fin decoded.atoms.size) (k : Nat) (target : Fin decoded.atoms.size)
    (query : decoded.query = .prizes basic none (.exactly k target)) :
    decoded.evaluate =
      Pokemon.Prize.experiment decoded.request.deck (fun c => decoded.request.classOf c basic)
        (fun prizes => decide ((prizes.filter (fun c => decoded.request.classOf c target)).card = k)) := by
  exact decoded.evaluate_prizeEvent_sound basic (.exactly k target) query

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
  let observation ← j.getObjVal? "observation"
  let kind ← (← observation.getObjVal? "kind").getStr?
  let event ← parseEvent m (input.length + 1) (← j.getObjVal? "event")
  if kind == "prizes" then
    let basic ← atom m (← observation.getObjVal? "basic")
    let handEvent ← (observation.getObjVal? "handEvent").toOption.mapM (parseEvent m (input.length + 1))
    return ⟨atoms, rows, .prizes basic handEvent event, ()⟩
  else
    let obs ← parseObservation m observation
    let catalog ← HandSource.parseCatalog ids (← j.getObjVal? "catalog")
    let tree ← HandSource.parseTree rows.size (input.length + 1) (← j.getObjVal? "sourceEvent")
    let req := requestOfRows m (rows.map Prod.snd) obs event
    if agrees : (tree.resolve req catalog).compile req (fun a => atoms[a]) = some req.event then
      return ⟨atoms, rows, .opening obs event, ⟨catalog, tree, agrees⟩⟩
    else throw "source event compilation differs from indexed event or printing flags"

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
  | .zeroConditionedMass => Json.mkObj [("status", toJson "zeroConditionedMass")]

private def WorkspaceRequest.sourceFields : WorkspaceRequest → List (String × Json)
  | ⟨_, _, .opening _ _, source⟩ =>
    [("catalog", HandSource.catalogJson source.catalog), ("sourceEvent", source.tree.json)]
  | ⟨_, _, .prizes .., _⟩ => []

/-- Reconstruct the wire request from the interpreted data, including the binary
tree resulting from parsing any left-associated operators. -/
def WorkspaceRequest.requestJson (decoded : WorkspaceRequest) : Json :=
  let req := decoded.request
  let rows := decoded.rows.mapIdx fun i row =>
    let flags := String.ofList (List.ofFn fun atom : Fin decoded.atoms.size =>
      if req.flags i atom then '1' else '0')
    Json.mkObj [("id", toJson row.1), ("qty", toJson (req.quantity i)), ("flags", toJson flags)]
  let observation := match decoded.query with
    | .opening obs _ => observationJson obs
    | .prizes basic handEvent _ =>
      let fields := [("kind", toJson "prizes"), ("basic", toJson basic.val)]
      Json.mkObj (fields ++ handEvent.toList.map (fun event => ("handEvent", eventJson event)))
  Json.mkObj ([("atoms", toJson decoded.atoms), ("printings", Json.arr rows),
    ("observation", observation), ("event", eventJson req.event)] ++ decoded.sourceFields)

def WorkspaceRequest.response (decoded : WorkspaceRequest) (result : Result) : Json :=
  Json.mkObj [("protocol", toJson (1 : Nat)), ("request", decoded.requestJson),
    ("result", resultJson result)]

end Pokemon.EvalInput

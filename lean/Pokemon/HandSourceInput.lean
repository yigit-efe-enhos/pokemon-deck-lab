import Lean.Data.Json
import Pokemon.ResolvedEvent
import Pokemon.Selector

/-! Source-side workspace input. The Racket parser has already substituted
variables. Names and categories are interpreted using supplied catalog fields;
other filters arrive with their independently resolved printing rows. -/

namespace Pokemon.EvalInput.HandSource

open Lean Pokemon.Eval

abbrev Catalog := Array (String × Pokemon.Selector.Facts)

def parseCatalog (ids : Array String) (input : Json) : Except String Catalog := do
  let catalog ← (← input.getArr?).mapM fun j => do
    let field := fun key => (j.getObjVal? key).bind Json.getStr?
    let id ← field "id"
    let facts : Pokemon.Selector.Facts := ⟨← field "name", ← field "category", ← field "subcategory"⟩
    return (id, facts)
  unless catalog.map Prod.fst == ids do throw "source catalog printing IDs differ from counting rows"
  return catalog

def catalogJson (catalog : Catalog) : Json := .arr <| catalog.map fun (id, f) =>
  Json.mkObj [("id", toJson id), ("name", toJson f.name), ("category", toJson f.category),
    ("subcategory", toJson f.subcategory)]

/-- Each source selector retains its unindexed DSL label. -/
inductive Filter where
  | catalog (selector : Pokemon.Selector)
  | rows (label : String) (members : Array Nat)

private def parseFilter (n : Nat) (j : Json) : Except String Filter := do
  let label ← (← j.getObjVal? "label").getStr?
  let kind ← (← j.getObjVal? "kind").getStr?
  if ["pokemon", "trainer", "energy"].contains label then
    unless kind == "category" do throw "expected a source category"
    return .catalog (.category label)
  if ["supporter", "item", "stadium"].contains label then
    unless kind == "trainerKind" do throw "expected a source Trainer subtype"
    return .catalog (.trainerKind label)
  if label.contains '(' || ["basic", "stage1", "stage2", "basic_energy", "special_energy", "rulebox"].contains label then
    unless kind == "rows" do throw "expected resolved source rows"
    let rows ← (← (← j.getObjVal? "rows").getArr?).mapM Json.getNat?
    unless rows.all (· < n) do throw "source printing row out of bounds"
    return .rows label rows
  unless kind == "name" do throw "expected a source card name"
  return .catalog (.name label)

private def filterLabel : Pokemon.Selector → String
  | .name n | .category n | .trainerKind n => n

private def Filter.json : Filter → Json
  | .rows label members =>
    Json.mkObj [("kind", toJson "rows"), ("label", toJson label), ("rows", toJson members)]
  | .catalog s =>
    let kind := match s with
      | .name _ => "name"
      | .category _ => "category"
      | .trainerKind _ => "trainerKind"
    Json.mkObj [("kind", toJson kind), ("label", toJson (filterLabel s))]

def Filter.resolve (req : Request m) (catalog : Catalog) : Filter → Resolved.Selector
  | .rows label members => ⟨label, members.toList.toFinset⟩
  | .catalog s => ⟨filterLabel s,
      s.resolve req.printings req.quantity (fun i => (catalog[i]?.map Prod.snd).getD default)⟩

/-- Original operators and arities, kept distinct from the compiled binary tree. -/
inductive SyntaxTree where
  | truth
  | falsity
  | inHand (s : Filter)
  | atLeast (k : Nat) (s : Filter)
  | atMost (k : Nat) (s : Filter)
  | exactly (k : Nat) (s : Filter)
  | allOf (args : List SyntaxTree)
  | anyOf (args : List SyntaxTree)
  | not (arg : SyntaxTree)

def parseTree (n : Nat) : Nat → Json → Except String SyntaxTree
  | 0, _ => .error "source event nesting exceeds input size"
  | fuel + 1, j => do
    let op ← (← j.getObjVal? "op").getStr?
    let args ← (← j.getObjVal? "args").getArr?
    match op, args.toList with
    | "true", [] => return .truth
    | "false", [] => return .falsity
    | "in_hand", [s] => return .inHand (← parseFilter n s)
    | "at_least", [k, s] => return .atLeast (← k.getNat?) (← parseFilter n s)
    | "at_most", [k, s] => return .atMost (← k.getNat?) (← parseFilter n s)
    | "exactly", [k, s] => return .exactly (← k.getNat?) (← parseFilter n s)
    | "and", args => return .allOf (← args.mapM (parseTree n fuel))
    | "or", args => return .anyOf (← args.mapM (parseTree n fuel))
    | "not", [e] => return .not (← parseTree n fuel e)
    | _, _ => throw s!"invalid source hand event {op} with {args.size} operands"

def SyntaxTree.resolve (req : Request m) (catalog : Catalog) : SyntaxTree → Resolved.HandEvent
  | .truth => .truth
  | .falsity => .falsity
  | .inHand s => .inHand (s.resolve req catalog)
  | .atLeast k s => .atLeast k (s.resolve req catalog)
  | .atMost k s => .atMost k (s.resolve req catalog)
  | .exactly k s => .exactly k (s.resolve req catalog)
  | .allOf args => .allOf (args.map (resolve req catalog))
  | .anyOf args => .anyOf (args.map (resolve req catalog))
  | .not e => .not (resolve req catalog e)

private def call (op : String) (args : List Json) : Json :=
  Json.mkObj [("op", toJson op), ("args", toJson args)]

def SyntaxTree.json : SyntaxTree → Json
  | .truth => call "true" []
  | .falsity => call "false" []
  | .inHand s => call "in_hand" [s.json]
  | .atLeast k s => call "at_least" [toJson k, s.json]
  | .atMost k s => call "at_most" [toJson k, s.json]
  | .exactly k s => call "exactly" [toJson k, s.json]
  | .allOf args => call "and" (args.map json)
  | .anyOf args => call "or" (args.map json)
  | .not e => call "not" [json e]

/-- An opening reaches the dispatcher only with evidence that the independent
source compilation produced the very indexed event that will be counted. -/
structure Checked (req : Request m) (labels : Fin m → String) where
  catalog : Catalog
  tree : SyntaxTree
  agrees : (tree.resolve req catalog).compile req labels = some req.event

end Pokemon.EvalInput.HandSource

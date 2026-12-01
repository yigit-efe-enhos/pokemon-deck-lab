import Pokemon.EvalInput

/-! The real Andrew Worlds exact-Budew query, resolved with the standard
catalog. The workspace integration test compares the live request to this
fixture. The kernel theorem below evaluates its typed printing rows. -/

namespace Pokemon.Prize.Examples

open Pokemon.Eval Pokemon.EvalInput

private def andrewJson := include_str "../fixtures/andrew-worlds-budew.json"

-- Materialize literal rows while elaborating. The library JSON parser uses
-- partial recursion, while the resulting literal is reducible in the kernel.
local elab "andrewRows%" : term => do
  match parseWorkspace andrewJson with
  | .error err => throwError "{err}"
  | .ok decoded => return Lean.toExpr decoded.rows

def andrewWorldsBudew : WorkspaceRequest where
  atoms := #["budew", "basic"]
  rows := andrewRows%
  query := .prizes 1 none (.exactly 2 0)
  source := ()

-- Check the full wire object, including the selector and observation indices.
#guard (Lean.Json.parse andrewJson).toOption == some andrewWorldsBudew.requestJson

-- Exercise the decoder and the compiled dispatch on the captured JSON.
#guard (parseWorkspace andrewJson).toOption.map (·.evaluate) == some (.ok (1525380 / 195938509))

/-- Closed computation at the dispatch used to produce the checker reply. -/
theorem andrewWorlds_bothBudew : andrewWorldsBudew.evaluate = .ok (1525380 / 195938509) := by
  decide +kernel

end Pokemon.Prize.Examples

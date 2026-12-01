import Pokemon.EvalExamples
import Pokemon.EvalInput

open Pokemon.Eval Pokemon.Eval.Examples

private def printResult (result : Result) : IO UInt32 :=
  match result with
  | .ok probability => do
      IO.println probability
      pure 0
  | .oversizedDraw => do
      IO.eprintln "draw exceeds deck size"
      pure 1
  | .zeroKeptMass => do
      IO.eprintln "kept-seven has zero mass"
      pure 1
  | .zeroConditionedMass => do
      IO.eprintln "no kept seven satisfies the hand event"
      pure 1

private def printExample (label : String) (req : Request m) : IO UInt32 := do
  IO.print s!"{label}: "
  printResult (run req)

def main (args : List String) : IO UInt32 := do
  match args with
  | ["riley"] =>
      for (label, req) in [("Budew raw seven", budewRaw), ("Budew kept seven", budewKept),
          ("Lillie's Determination raw seven", lillieRaw), ("Lillie's Determination kept seven", lillieKept)] do
        let status ← printExample label req
        if status != 0 then return status
      pure 0
  | ["overlap"] =>
      let status ← printExample "Riley overlap" budewOverlap
      if status != 0 then return status
      printExample "Riley with deliberately altered first-match flags" budewFirstMatch
  | ["partial-overlap"] =>
      let status ← printExample "Partial overlap raw draw of two" partialOverlapDraw
      if status != 0 then return status
      printExample "Partial overlap kept seven" partialOverlapKept
  | ["json"] =>
      let stdin ← IO.getStdin
      let line ← stdin.getLine
      match Pokemon.EvalInput.parse line with
      | .error err => do
          IO.eprintln err
          pure 1
      | .ok ⟨_, req⟩ => printResult (run req)
  | ["workspace-json"] =>
      let stdin ← IO.getStdin
      let line ← stdin.getLine
      match Pokemon.EvalInput.parseWorkspace line with
      | .error err => do
          IO.eprintln err
          pure 1
      | .ok decoded => do
          IO.println (decoded.response decoded.evaluate).compress
          pure 0
  | _ =>
      IO.eprintln "usage: opening-eval riley|overlap|partial-overlap|json|workspace-json"
      pure 2

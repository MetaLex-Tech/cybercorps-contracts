import Lean.Replay

/-! Recheck the compiled project declarations in an environment that
    initially contains only Init, Std and their imports. This uses Lean's kernel
    again. The source translators and EVM are outside this check. -/
open Lean

def main : IO Unit := do
  initSearchPath (← findSysroot)
  let base ← importModules #[{module := `Init}, {module := `Std}] {} (trustLevel := 0)
  let full ← importModules #[{module := `Cyber}] {} (trustLevel := 0)
  let mut work : Std.HashMap Name ConstantInfo := {}
  let mut helpers := 0
  for (name, ci) in full.constants do
    if base.constants.contains name then continue
    if let .axiomInfo _ := ci then throw <| IO.userError s!"Unexpected new axiom {name}"
    -- Lean generates a partial executable copy of some recursive
    -- functions. The kernel checks their safe logical definitions.
    if ci.isPartial then
      if let .str original "_unsafe_rec" := name then
        if full.isSafeDefinition original then
          helpers := helpers + 1
          continue
    if ci.isUnsafe || ci.isPartial then
      throw <| IO.userError s!"Cannot replay {name}"
    work := work.insert name ci
  if work.isEmpty then throw <| IO.userError "No declarations to check"
  let checked ← Environment.replay work base
  for (name, _) in work do
    unless checked.constants.contains name do throw <| IO.userError s!"Missing declaration {name}"
  IO.println s!"Replayed {work.size} project declarations through the Lean kernel on top of Init and Std."
  IO.println s!"Excluded {helpers} compiler-generated executable copies of safe recursive functions."

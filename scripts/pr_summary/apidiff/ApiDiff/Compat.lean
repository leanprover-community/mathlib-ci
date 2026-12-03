import Lean.Elab.Term

/-!
# Across toolchains

The package is built with the toolchain of the checkout it reads, so it must build at each
toolchain of the corpus. Where Lean's API differs between them, the term to elaborate is chosen
here, at compile time, by what the toolchain declares.
-/

namespace ApiDiff

open Lean Elab Term

/-- `setUnlogged% ext env s`: `ext.setState env s` for the whole environment, not logged as a
change about a declaration. From v4.36.0-rc1, an extension can log its writes, and then a write
must say how it is logged, or it panics: the matchers' extension does. Before, no write is
logged and `setState` takes no `log`. -/
elab "setUnlogged% " ext:term:max env:term:max s:term:max : term <= expectedType => do
  let stx ← if (← getEnv).contains `Lean.EnvExtension.WriteLog then
      `(Lean.EnvExtension.setState (asyncMode := .sync) (log := .unlogged) $ext $env $s)
    else
      `(Lean.EnvExtension.setState (asyncMode := .sync) $ext $env $s)
  elabTerm stx expectedType

end ApiDiff

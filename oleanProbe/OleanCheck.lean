import Lean

/-!
# PROBE: statements graded from the base's oleans (`OLEAN_PLAN.md`, P1)

The head's `Mathlib` is imported. For each selected module, the base's public `.olean` is read
with `readModuleData`, without importing it, and each base constant is paired by name with the
head's constant, wherever that now lives. A pair is compared structurally first, then graded in
`MetaM` in the head's environment:

* `same`: structurally equal, binder names and binder infos included (`mdata` ignored; two
  hygienic names, such as `inst._@…_hyg.49`, count as equal);
* `binder-names`: only binder names differ;
* `binder-info`: binder infos differ, and maybe names (`{a}` → `(a)` breaks callers);
* `universe-names`: equal once the base's universe parameters are renamed to the head's, in
  canonical order (by first appearance in the type, then as declared), as the dumper's hasher
  numbers them; `uord` says that the declared order changed too;
* `proofs`: equal once every proof is erased as the dumper erases them (an application headed
  by a theorem, or a `fun` whose body is one);
* `deps`: equal but for the implicit arguments of constants whose own types changed in the PR,
  each compared by its explicit arguments only: the statement differs only because something
  it applies does, which is reported on its own;
* `defeq-reducible`, `defeq-instances`, `defeq-default`: `isDefEq` at that transparency, tried
  in that order, with a heartbeat limit;
* `not-defeq`, `timeout`, `unknown` (the base term names a constant the head lacks), `error`.

Each grade but `same` is written as a JSONL row, with flags: `bi` (the binder infos of the
leading telescope differ, which `isDefEq` does not see), `key` (the head symbol that `rw` keys
on differs: the left-hand side's for an `=`, `↔` or `HEq` conclusion, else the conclusion's),
`lp` (the number of universe parameters differs), `inst` (equal once instance-implicit
arguments are erased as well as proofs: an instance path, the comparator's T2), `c` (the
constants only one side mentions, up to 8 each), `dc` (the constants the base's term mentions
whose own types changed in the PR, found by a first pass of the structural steps over every
selected module) and `bn` (the first pair of binder names that differ).
-/

open Lean Meta

namespace OleanCheck

/-- A constant's kind as declared. A module's public `.olean` exports a theorem, and a definition
that is not exposed, as an axiom; `privateConstKindsExt` records the original kind. -/
def kind : ConstantKind → String
  | .axiom => "ax" | .defn => "def" | .thm => "thm" | .opaque => "opaq" | .quot => "quot"
  | .induct => "ind" | .ctor => "ctor" | .recursor => "rec"

/-- The name `privateConstKindsExt` registers its entries under. -/
def kindsExt : Name := (Name.mkNum `_private.Lean.OriginalConstKind 0) ++ `Lean.privateConstKindsExt

/-- The original kinds recorded in a module's `.olean`. -/
unsafe def originalKinds (d : ModuleData) : NameMap ConstantKind :=
  match d.entries.find? (·.1 == kindsExt) with
  | some (_, es) => es.foldl (init := {}) fun m e =>
    let (n, k) : Name × ConstantKind := unsafeCast e
    m.insert n k
  | none => {}

/-! ## Structural comparison -/

structure Flags where
  names : Bool := false
  infos : Bool := false
  /-- The first pair of binder names that differ. -/
  namePair : Option (Name × Name) := none

/-- Two binder names differ unless they are equal or both hygienic (`inst._@…_hyg.49`): no
caller can write a hygienic name, so renumbering one changes nothing. -/
def Flags.name (f : Flags) (n n' : Name) : Flags :=
  if n == n' || (n.hasMacroScopes && n'.hasMacroScopes) then f
  else { f with names := true, namePair := f.namePair <|> some (n, n') }

/-- Is `e` a proof the dumper erases: an application headed by a theorem, or a `fun` whose body
is one? `isThm` says which constants are theorems on this side. -/
def isErasedProof (isThm : Name → Bool) : Expr → Bool
  | .lam _ _ b _ => isErasedProof isThm b
  | .mdata _ e => isErasedProof isThm e
  | e => match e.getAppFn with
    | .const c _ => isThm c
    | _ => false

/-- Which arguments of an application of a constant to compare: given the constant, the masks
for the base's side and the head's (`true` = compare; arguments past a mask are compared), or
`none` to compare the application as it is. -/
abbrev SpineRule := Name → Option (Array Bool × Array Bool)

/-- The arguments a mask keeps. -/
def keep (mask : Array Bool) (args : Array Expr) : Array Expr := Id.run do
  let mut out := #[]
  for h : i in [0:args.size] do
    if mask.getD i true then out := out.push args[i]
  return out

/-- Structural equality, ignoring `mdata`, recording whether binder names or infos differ.
Levels are compared up to `Level.isEquiv`. With `erase`, two erased proofs are equal. With
`spine`, two applications of the same constant are compared on the arguments the rule keeps:
dropping instance-implicit arguments makes an instance path compare equal, and a coercion
swapped for another not. -/
partial def cmp (isThmB isThmH : Name → Bool) (erase : Bool) (a b : Expr)
    (spine : Option SpineRule := none) : StateM Flags Bool := do
  let a := a.consumeMData
  let b := b.consumeMData
  if erase && isErasedProof isThmB a && isErasedProof isThmH b then return true
  match a, b with
  | .bvar i, .bvar j => return i == j
  | .fvar i, .fvar j => return i == j
  | .mvar i, .mvar j => return i == j
  | .sort u, .sort v => return u.isEquiv v
  | .const n us, .const m vs =>
    return n == m && us.length == vs.length && (us.zip vs).all fun (u, v) => u.isEquiv v
  | .app f x, .app g y =>
    if let some rule := spine then
      if let .const n _ := a.getAppFn then
        if b.getAppFn.isConstOf n then
          if let some (mb, mh) := rule n then
            let (xs, ys) := (keep mb a.getAppArgs, keep mh b.getAppArgs)
            if xs.size != ys.size then return false
            for x in xs, y in ys do
              unless ← go x y do return false
            return true
    return (← go f g) && (← go x y)
  | .lam n d e bi, .lam n' d' e' bi' => binder n d e bi n' d' e' bi'
  | .forallE n d e bi, .forallE n' d' e' bi' => binder n d e bi n' d' e' bi'
  | .letE n t v e _, .letE n' t' v' e' _ =>
    modify (·.name n n')
    return (← go t t') && (← go v v') && (← go e e')
  | .lit l, .lit l' => return l == l'
  | .proj s i e, .proj s' i' e' => return s == s' && i == i' && (← go e e')
  | _, _ => return false
where
  go a b := cmp isThmB isThmH erase a b spine
  binder n d e bi n' d' e' bi' := do
    modify (·.name n n')
    if bi != bi' then modify ({ · with infos := true })
    return (← go d d') && (← go e e')

/-- For each leading binder of a type, whether `p` holds of its binder info. -/
def binderMask (p : BinderInfo → Bool) (type : Expr) : Array Bool := Id.run do
  let mut out := #[]
  let mut e := type
  while true do
    match e with
    | .forallE _ _ b bi => out := out.push (p bi); e := b
    | .mdata _ b => e := b
    | _ => break
  return out

/-- Compare every argument but the instance-implicit ones, by the head's signature. -/
def instRule (env : Environment) : SpineRule := fun n =>
  (env.find? n).map fun c =>
    let m := binderMask (· != .instImplicit) c.type
    (m, m)

/-- Compare only the explicit arguments of a constant whose type changed, each side by its own
signature: `changed` maps such a constant to its base type. -/
def depsRule (env : Environment) (changed : NameMap Expr) : SpineRule := fun n => do
  let tb ← changed.find? n
  let c ← env.find? n
  return (binderMask (· == .default) tb, binderMask (· == .default) c.type)

/-- The universe parameters in canonical order: by first appearance in `e`, then the rest as
declared. -/
def canonical (lps : List Name) (e : Expr) : List Name :=
  let seen := (collectLevelParams {} e).params.toList.filter lps.contains
  seen ++ lps.filter (!seen.contains ·)

/-- The binder infos of the leading `∀` telescope, as one character each. -/
def binderShape : Expr → String
  | .forallE _ _ b bi => (match bi with
      | .default => "(" | .implicit => "{" | .strictImplicit => "⦃" | .instImplicit => "[") ++
      binderShape b
  | .mdata _ e => binderShape e
  | _ => ""

/-- The head symbol `rw` keys on, syntactically: strip the leading `∀`s; for an `Eq`, `Iff` or
`HEq` conclusion take its left-hand side; then the head of that application, with its number of
arguments. A bound variable is named by its position in the telescope. -/
def rwKey (e : Expr) : String := Id.run do
  let mut e := e
  let mut depth := 0
  while true do
    match e with
    | .forallE _ _ b _ => e := b; depth := depth + 1
    | .mdata _ b => e := b
    | _ => break
  let lhs := match e.getAppFn.constName?, e.getAppNumArgs with
    | some ``Eq, 3 => e.getArg! 1
    | some ``Iff, 2 => e.getArg! 0
    | some ``HEq, 4 => e.getArg! 1
    | _, _ => e
  let lhs := lhs.consumeMData
  let f := lhs.getAppFn
  let head := match f with
    | .const n _ => n.toString
    | .bvar i => s!"#{depth - 1 - i}"
    | .sort _ => "Sort" | .lit _ => "lit" | .lam .. => "fun" | .forallE .. => "∀"
    | .proj s i _ => s!"{s}.{i + 1}"
    | _ => "?"
  return s!"{head}/{lhs.getAppNumArgs}"

/-! ## Grading -/

structure Grade where
  grade : String
  bi : Bool := false
  key : Option (String × String) := none
  uord : Bool := false
  lp : Option (Nat × Nat) := none
  msg : Option String := none
  ms : Nat := 0
  /-- Equal once instance-implicit arguments are erased too: an instance path. -/
  inst : Bool := false
  /-- The constants only the base's term mentions, and those only the head's does. -/
  consts : Option (Array Name × Array Name) := none
  /-- The first pair of binder names that differ. -/
  names : Option (Name × Name) := none
  /-- The constants the base's term mentions whose own types changed in the PR. -/
  deps : Array Name := #[]

def Grade.fields (g : Grade) : List (String × Json) :=
  [("g", toJson g.grade)] ++
  (if g.bi then [("bi", toJson true)] else []) ++
  (match g.key with | some (a, b) => [("key", toJson #[a, b])] | none => []) ++
  (if g.uord then [("uord", toJson true)] else []) ++
  (match g.lp with | some (a, b) => [("lp", toJson #[a, b])] | none => []) ++
  (match g.msg with | some m => [("msg", toJson m)] | none => []) ++
  (if g.ms > 0 then [("ms", toJson g.ms)] else []) ++
  (if g.inst then [("inst", toJson true)] else []) ++
  (match g.consts with | some (a, b) => [("c", toJson #[a, b])] | none => []) ++
  (match g.names with | some (a, b) => [("bn", toJson #[a, b])] | none => []) ++
  (if g.deps.isEmpty then [] else [("dc", toJson g.deps)])

structure CheckConfig where
  heartbeats : Nat := 200000
  /-- Grade a definition's value by `isDefEq` too, where it differs beyond proofs. -/
  values : Bool := false
  /-- Erase proofs before `isDefEq` (the `proofs` grade). Without it, `isDefEq` sees them. -/
  erase : Bool := true

/-- Run `x` with a fresh heartbeat budget, catching runtime exceptions too. -/
def guarded (x : MetaM α) : MetaM (Except String α) :=
  tryCatchRuntimeEx (withCurrHeartbeats (.ok <$> x)) fun e => do
    if e.isMaxHeartbeat then return .error "timeout"
    return .error (← e.toMessageData.toString)

/-- The structural steps, 1 to 3: as they are, with the base's universes renamed to the head's,
and with proofs erased. -/
structure Structural where
  /-- The grade, if one of the three steps finds the terms equal. -/
  grade : Option String
  /-- The base's term with its universes renamed. -/
  ren : Expr
  /-- The base's universe parameters with no counterpart in the head's, in canonical order. -/
  rest : List Name
  uord : Bool
  lp : Option (Nat × Nat)
  names : Option (Name × Name)

def structural (cfg : CheckConfig) (isThmB isThmH : Name → Bool) (lpb lph : List Name)
    (eb eh : Expr) : Structural :=
  let gradeOf (fl : Flags) (g : String) := if fl.infos then "binder-info" else g
  -- 1. as they are
  let (ok, fl) := (cmp isThmB isThmH false eb eh).run {}
  if ok then
    { grade := gradeOf fl (if fl.names then "binder-names" else "same"), ren := eb, rest := [],
      uord := false, lp := none, names := fl.namePair }
  else
  -- 2. universes renamed, in canonical order
  let cb := canonical lpb eb
  let ch := canonical lph eh
  let n := min cb.length ch.length
  let σ : List (Name × Name) := (cb.take n).zip (ch.take n)
  let uord := cb.length == ch.length && lpb.map (fun u => (σ.lookup u).getD u) != lph
  let lp := if lpb.length != lph.length then some (lpb.length, lph.length) else none
  let ren := eb.instantiateLevelParams (σ.map (·.1)) (σ.map (mkLevelParam ·.2))
  let base := { grade := none, ren, rest := cb.drop n, uord, lp, names := none : Structural }
  let (ok, fl) := (cmp isThmB isThmH false ren eh).run {}
  if ok then
    { base with grade := gradeOf fl (if lp.isSome then "universes" else "universe-names"),
                names := fl.namePair }
  else
  -- 3. proofs erased
  let (ok, fl) := (cmp isThmB isThmH true ren eh).run {}
  if ok && cfg.erase then { base with grade := gradeOf fl "proofs", names := fl.namePair }
  else base

/-- Grade the base term `eb` (with universe parameters `lpb`) against the head term `eh`
(`lph`). `isThmB` and `isThmH` say which constants were declared as theorems on each side.
`changed` maps each constant whose type the structural steps find changed to its base type. -/
def gradeTerms (cfg : CheckConfig) (isThmB isThmH : Name → Bool) (changed : NameMap Expr)
    (lpb lph : List Name) (eb eh : Expr) (isType : Bool) : MetaM Grade := do
  let env ← getEnv
  let extra (g : Grade) : Grade :=
    if !isType then g else
    let (sb, sh) := (binderShape eb, binderShape eh)
    let (kb, kh) := (rwKey eb, rwKey eh)
    { g with bi := sb != sh, key := if kb != kh then some (kb, kh) else none }
  let st := structural cfg isThmB isThmH lpb lph eb eh
  let (ren, uord, lp) := (st.ren, st.uord, st.lp)
  if let some g := st.grade then
    return extra { grade := g, uord, lp, names := st.names }
  -- what differs: instance arguments only, which constants, and which of them changed
  let (inst, _) := (cmp isThmB isThmH true ren eh (some (instRule env))).run {}
  let (cb', ch') := (ren.getUsedConstants, eh.getUsedConstants)
  let consts := (cb'.filter (!ch'.contains ·), ch'.filter (!cb'.contains ·))
  let consts := if consts.1.isEmpty && consts.2.isEmpty then none
    else some (consts.1.qsort Name.lt |>.extract 0 8, consts.2.qsort Name.lt |>.extract 0 8)
  let deps := cb'.filter (fun n => changed.contains n && !isThmB n) |>.qsort Name.lt |>.extract 0 8
  let g : Grade := { grade := "", uord, lp, inst, consts, deps }
  -- 3b. equal but for the implicit arguments of constants whose types changed
  let (depsOnly, _) := (cmp isThmB isThmH true ren eh (some (depsRule env changed))).run {}
  if !deps.isEmpty && depsOnly then
    return extra { g with grade := "deps" }
  -- 4. definitional equality, in the head's environment
  let missing := cb'.filter (!env.contains ·)
  unless missing.isEmpty do
    return extra { g with grade := "unknown", msg := some (toString missing.toList) }
  if !isType && !cfg.values then
    return { g with grade := "differs" }
  -- base universes with no head counterpart become level metavariables
  let ren ← if st.rest.isEmpty then pure ren else do
    let us ← st.rest.mapM fun _ => mkFreshLevelMVar
    pure (ren.instantiateLevelParams st.rest us)
  let t0 ← IO.monoMsNow
  let mut grade := "not-defeq"
  let mut msg := none
  for (t, label) in [(TransparencyMode.reducible, "defeq-reducible"),
      (.instances, "defeq-instances"), (.default, "defeq-default")] do
    match ← guarded (withTransparency t (isDefEq ren eh)) with
    | .ok true => grade := label; break
    | .ok false => pure ()
    | .error m => grade := if m == "timeout" then "timeout" else "error"; msg := some m; break
  return extra { g with grade, msg, ms := (← IO.monoMsNow) - t0 }

end OleanCheck

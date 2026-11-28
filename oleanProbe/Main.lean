import OleanCheck

/-!
# PROBE: the checker's executable (`OLEAN_PLAN.md`, P1)

```
lake --dir path/to/oleanProbe build            # from the head's mathlib checkout
lake env path/to/oleanProbe/.lake/build/bin/oleancheck \
  --base-dir DIR --modules FILE --out FILE [--load-exts] [--private] [--values] [--no-erase] \
  [--heartbeats N]
```

`DIR` holds the base's public `.olean`s of the modules listed in `FILE`, one module per line, at
`DIR/Mathlib/…/X.olean`. The head's `Mathlib` is imported from the search path. A row is written
for each base constant that is not the same as the head's, for each base constant the head lacks
(`"s": "gone"`), and for each constant of a listed module's head `.olean` that the base's lacks
(`"s": "new"`). Internal names (`foo._proof_1`, `foo._unary`, private names) are skipped, as the
dumper skips them, and counted. Unsafe constants are not skipped, though the dumper skips them:
their rows say `"unsafe": true`. A theorem's value is not compared. Each module's counts and time go to stdout.
-/

open Lean Meta OleanCheck

structure Args where
  baseDir : System.FilePath := ""
  modules : System.FilePath := ""
  out : System.FilePath := ""
  root : Name := `Mathlib
  loadExts : Bool := false
  level : OLeanLevel := .exported
  cfg : CheckConfig := {}

def usage : String :=
  "usage: oleancheck --base-dir DIR --modules FILE --out FILE [--root MOD] [--load-exts] \
  [--private] [--values] [--no-erase] [--heartbeats N]"

partial def parse : List String → Args → Option Args
  | [], a => if a.baseDir.toString.isEmpty || a.modules.toString.isEmpty || a.out.toString.isEmpty
      then none else some a
  | "--base-dir" :: d :: r, a => parse r { a with baseDir := d }
  | "--modules" :: f :: r, a => parse r { a with modules := f }
  | "--out" :: f :: r, a => parse r { a with out := f }
  | "--root" :: m :: r, a => parse r { a with root := m.toName }
  | "--load-exts" :: r, a => parse r { a with loadExts := true }
  | "--private" :: r, a => parse r { a with level := .private }
  | "--values" :: r, a => parse r { a with cfg := { a.cfg with values := true } }
  | "--no-erase" :: r, a => parse r { a with cfg := { a.cfg with erase := false } }
  | "--heartbeats" :: n :: r, a =>
    n.toNat?.bind fun n => parse r { a with cfg := { a.cfg with heartbeats := n } }
  | _, _ => none

def runMeta (env : Environment) (hb : Nat) (x : MetaM α) : IO α := do
  let ctx : Core.Context := { fileName := "<oleancheck>", fileMap := default,
                              maxHeartbeats := hb * 1000 }
  Prod.fst <$> (x.run' {} {}).toIO ctx { env }

def moduleOf (env : Environment) (n : Name) : Name :=
  match env.getModuleIdxFor? n with
  | some i => env.allImportedModuleNames[i.toNat]?.getD .anonymous
  | none => .anonymous

unsafe def main (argv : List String) : IO UInt32 := do
  let some a := parse argv ({} : Args) | IO.eprintln usage; return 2
  initSearchPath (← findSysroot)
  if a.loadExts then enableInitializersExecution
  let t0 ← IO.monoMsNow
  -- `leakEnv`: the environment lives until the process exits. Freeing it touches every imported
  -- constant, which after a cold import cost seconds of page faults (#45526: 20 s).
  let env ← importModules #[{ module := a.root }] {} (trustLevel := 1024) (leakEnv := true)
    (loadExts := a.loadExts) (level := a.level)
  let env := if a.level == .exported then env.setExporting true else env
  IO.println s!"imported {a.root} in {(← IO.monoMsNow) - t0} ms \
    (loadExts {a.loadExts}, level {repr a.level})"
  let mods := (← IO.FS.lines a.modules).filter (!·.isEmpty) |>.map String.toName
  let h ← IO.FS.Handle.mk a.out .write
  let emit (fields : List (String × Json)) : IO Unit := h.putStrLn (Json.mkObj fields).compress
  let mut total : Std.HashMap String Nat := {}
  let tAll ← IO.monoMsNow
  let internal (n : Name) := n.isInternalDetail || isPrivateName n
  -- A private `_proof_n` is exported by neither side, so a term that mentions one cannot look it
  -- up: it is a proof by its name.
  let isProofName (n : Name) : Bool := match n with
    | .str _ s => s.startsWith "_proof_"
    | _ => false
  let isThmH (n : Name) : Bool := wasOriginallyTheorem env n || (!env.contains n && isProofName n)
  let origH (c : ConstantInfo) : ConstantKind :=
    (getOriginalConstKind? env c.name).getD (.ofConstantInfo c)
  -- Each module's two sides, read once.
  let mut sides : Array (Name × Array ConstantInfo × NameMap ConstantKind × Array ConstantInfo) := #[]
  for mod in mods do
    let bpath := modToFilePath a.baseDir mod "olean"
    let hpath ← findOLean mod
    let bdata? ← if ← bpath.pathExists then some <$> readModuleData bpath else pure none
    let hconsts ← if ← hpath.pathExists then pure (← readModuleData hpath).1.constants else pure #[]
    sides := sides.push (mod, bdata?.map (·.1.constants) |>.getD #[],
      bdata?.map (originalKinds ·.1) |>.getD {}, hconsts)
  let ctx (bconsts : Array ConstantInfo) (bkinds : NameMap ConstantKind) :=
    let bmap : NameMap ConstantInfo := bconsts.foldl (fun m c => m.insert c.name c) {}
    let origB (c : ConstantInfo) : ConstantKind := (bkinds.find? c.name).getD (.ofConstantInfo c)
    let isThmB (n : Name) : Bool := match bmap.find? n with
      | some c => origB c == .thm
      | none => isThmH n
    (bmap, origB, isThmB)
  -- First pass: the constants, internal ones included, whose types the structural steps find
  -- changed. A base term that mentions one can differ only because of it.
  let mut changed : NameMap Expr := {}
  for (_, bconsts, bkinds, _) in sides do
    let (_, _, isThmB) := ctx bconsts bkinds
    for b in bconsts do
      if let some hc := env.find? b.name then
        if (structural a.cfg isThmB isThmH b.levelParams hc.levelParams b.type hc.type).grade.isNone then
          changed := changed.insert b.name b.type
  IO.println s!"first pass: {changed.size} constants with changed types, \
    {(← IO.monoMsNow) - tAll} ms"
  let mut tEnd ← IO.monoMsNow
  let mut gaps := 0
  for (mod, bconsts, bkinds, hconsts) in sides do
    let t1 ← IO.monoMsNow
    gaps := gaps + (t1 - tEnd)
    let (bmap, origB, isThmB) := ctx bconsts bkinds
    let mut counts : Std.HashMap String Nat := {}
    let bump (c : Std.HashMap String Nat) (k : String) := c.insert k (c.getD k 0 + 1)
    for b in bconsts do
      if internal b.name then counts := bump counts "internal"; continue
      let (kb, base) := (origB b, [("n", toJson b.name), ("bm", toJson mod), ("k", toJson (kind (origB b)))])
      let some hc := env.find? b.name
        | emit (base ++ [("s", toJson "gone")]); counts := bump counts "gone"; continue
      let kh := origH hc
      let hm := moduleOf env b.name
      let tg : Grade ← runMeta env a.cfg.heartbeats <|
        gradeTerms a.cfg isThmB isThmH changed b.levelParams hc.levelParams b.type hc.type true
      -- a theorem's proof is irrelevant, and the public `.olean` does not have it anyway
      let (vb, vh) := (b.value? (allowOpaque := true), hc.value? (allowOpaque := true))
      let vg : Option Grade ← if kb != .defn || kh != .defn then pure none else
        match vb, vh with
        | some x, some y => do
          let g ← runMeta env a.cfg.heartbeats
            (gradeTerms a.cfg isThmB isThmH changed b.levelParams hc.levelParams x y false)
          pure (some g)
        | none, none => pure none
        | some _, none => pure (some { grade := "value-gone" })
        | none, some _ => pure (some { grade := "value-new" })
      let sameKind := kb == kh
      let sameLps := b.levelParams == hc.levelParams
      let vsame := vg.all (·.grade == "same")
      if sameKind && sameLps && tg.grade == "same" && vsame && !tg.bi && tg.key.isNone then
        counts := bump counts "same"; continue
      counts := bump counts s!"t:{tg.grade}"
      if let some g := vg then
        unless g.grade == "same" do counts := bump counts s!"v:{g.grade}"
      emit <| base ++
        (if b.isUnsafe || hc.isUnsafe then [("unsafe", toJson true)] else []) ++
        (if hm != mod then [("m", toJson hm)] else []) ++
        (if sameKind then [] else [("kh", toJson (kind kh))]) ++
        (if sameLps then [] else [("u", Json.arr #[toJson b.levelParams, toJson hc.levelParams])]) ++
        [("t", Json.mkObj tg.fields)] ++
        (match vg with | some g => [("v", Json.mkObj g.fields)] | none => [])
    for c in hconsts do
      unless bmap.contains c.name || internal c.name do
        emit [("n", toJson c.name), ("m", toJson mod), ("k", toJson (kind (origH c))),
          ("s", toJson "new")]
        counts := bump counts "new"
    let ms := (← IO.monoMsNow) - t1
    tEnd ← IO.monoMsNow
    let summary := counts.toList.toArray.qsort (·.1 < ·.1) |>.map fun (k, n) => s!"{k} {n}"
    IO.println s!"{mod}: {bconsts.size} base, {hconsts.size} head, {ms} ms: {", ".intercalate summary.toList}"
    for (k, n) in counts.toList do total := total.insert k (total.getD k 0 + n)
  let summary := total.toList.toArray.qsort (·.1 < ·.1) |>.map fun (k, n) => s!"{k} {n}"
  IO.println s!"all {mods.size} modules, {(← IO.monoMsNow) - tAll} ms \
    (between modules {gaps} ms): {", ".intercalate summary.toList}"
  return 0

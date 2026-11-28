import ApiDiff

/-!
    apidiff index LOOKUP [--out FILE]
    apidiff run (--base-index FILE | --base-dir DIR) [--profile FILE] [--work DIR]

Run from a project checkout with its head's oleans, under `lake env`, so that the search path is
the checkout's:

```
lake --dir path/to/apidiff build
lake env path/to/apidiff/.lake/build/bin/apidiff run --base-index BASE.idx
```

* `index` writes the checkout's index (`ApiDiff.Index`): its toolchain, its dependencies'
  revisions, and for each module that LOOKUP, the output of `lake exe cache lookup 'Mathlib.+'`,
  lists, its archive's name and its olean files' Lake hashes. To standard output, or FILE.
* `run` reads both sides (`ApiDiff.Base`): the head's environment from the checkout's build, and
  the base view, from the head's build and the base's own files of the modules whose olean files
  differ. With `--base-index`, the base is the commit whose index FILE is, and its files come
  from Cache's archives; with `--base-dir`, from the project built in DIR. It writes
  `WORK/selection.tsv`, the modules whose files are the base's and why, and says on standard
  error what it selected, fetched and imported. The analysis comes next.

The profile is `profiles/mathlib.toml` beside the package, unless `--profile` names one. WORK is
`.lake/apidiff` in the checkout unless `--work` names it; `run` empties its `ltar/` and `base/`
first.

Exits 0 on success, 1 if a side cannot be read, and 2 on a bad command line.
-/

open Lean System ApiDiff

def usage : String := "\n".intercalate [
  "usage: apidiff index LOOKUP [--out FILE]",
  "       apidiff run (--base-index FILE | --base-dir DIR) [--profile FILE] [--work DIR]"]

/-- The command line's options, `--name value` each, and its other words. -/
def parseOpts (known : List String) :
    List String → Except String (Array String × Array (String × String))
  | [] => pure (#[], #[])
  | a :: rest =>
    if a.startsWith "--" then
      if !known.contains a then throw s!"no option {a}" else
      match rest with
      | v :: rest => do
        let (ws, m) ← parseOpts known rest
        if m.any (·.1 == a) then throw s!"{a} is given twice"
        pure (ws, #[(a, v)] ++ m)
      | [] => throw s!"{a} takes a value"
    else do
      let (ws, m) ← parseOpts known rest
      pure (#[a] ++ ws, m)

def opt? (opts : Array (String × String)) (name : String) : Option String :=
  opts.find? (·.1 == name) |>.map (·.2)

def say (msg : String) : IO Unit := IO.eprintln s!"apidiff: {msg}"

def secs (ms : Nat) : String :=
  let cs := (ms + 5) / 10
  s!"{cs / 100}.{if cs % 100 < 10 then "0" else ""}{cs % 100} s"

def mb (bytes : Nat) : String :=
  let d := (bytes + 50000) / 100000
  s!"{d / 10}.{d % 10} MB"

def timed (act : IO α) : IO (α × Nat) := do
  let t0 ← IO.monoMsNow
  let a ← act
  return (a, (← IO.monoMsNow) - t0)

def envSummary (env : Environment) : String :=
  s!"{env.header.moduleNames.size} modules, {env.constants.map₁.size} constants"

/-- The modules under the roots that `a` has and `b` lacks, sorted as strings. -/
def modulesOnly (roots : Array Name) (a b : Environment) : Array Name :=
  let has : NameSet := b.header.moduleNames.foldl (·.insert ·) {}
  a.header.moduleNames.filter (fun m => roots.any (·.isPrefixOf m) && !has.contains m)
    |>.qsort (moduleString · < moduleString ·)

def listSome (ms : Array Name) : String :=
  let shown := ", ".intercalate (ms.toList.take 5 |>.map moduleString)
  if ms.isEmpty then "none" else if ms.size ≤ 5 then shown else s!"{ms.size}, such as {shown}"

/-- A bad command line: the usage, and exit code 2. -/
def badUsage (e : String) : IO UInt32 := do
  IO.eprintln s!"apidiff: {e}\n{usage}"
  return 2

def defaultProfile : IO FilePath := do
  -- The executable is `PKG/.lake/build/bin/apidiff`.
  let some pkg := (← IO.appDir).parent.bind (·.parent) |>.bind (·.parent)
    | throw <| .userError "cannot find the package's directory; give --profile"
  return pkg / "profiles" / "mathlib.toml"

def index (args : List String) : IO UInt32 := do
  let (ws, opts) ← match parseOpts ["--out"] args with
    | .ok r => pure r
    | .error e => return ← badUsage e
  let #[lookup] := ws | badUsage "index takes one LOOKUP file"
  initSearchPath (← findSysroot)
  let entries := parseLookup (← IO.FS.readFile lookup)
  if entries.isEmpty then throw <| .userError s!"{lookup} lists no module's archive"
  let idx ← Index.ofLookup (← searchPathRef.get) entries
  match opt? opts "--out" with
  | some f => IO.FS.writeFile f idx.render; say s!"{idx.entries.size} modules in {f}"
  | none => IO.print idx.render
  return 0

def run (args : List String) : IO UInt32 := do
  let (ws, opts) ← match parseOpts ["--base-index", "--base-dir", "--profile", "--work"] args with
    | .ok r => pure r
    | .error e => return ← badUsage e
  unless ws.isEmpty do return ← badUsage s!"run takes no {ws[0]!}"
  if (opt? opts "--base-index").isSome == (opt? opts "--base-dir").isSome then
    return ← badUsage "run needs one of --base-index and --base-dir"
  let profile ← Profile.load <| ← match opt? opts "--profile" with
    | some p => pure (p : FilePath)
    | none => defaultProfile
  let work : FilePath := (opt? opts "--work").getD ((".lake" : FilePath) / "apidiff").toString
  initSearchPath (← findSysroot)
  let headSp ← searchPathRef.get
  let (headTc, headPkgs) ← readProject "."
  let (base, baseDir?) ← match opt? opts "--base-index", opt? opts "--base-dir" with
    | some f, none => do
      let idx ← IO.ofExcept <| (Index.parse (← IO.FS.readFile f)).mapError (s!"{f}: " ++ ·)
      say s!"the base: {f}, {idx.entries.size} modules, {idx.toolchain}"
      pure (idx, none)
    | none, some d => do
      let idx ← Index.ofBuildDir d
      say s!"the base: {d}, {idx.entries.size} modules, {idx.toolchain}"
      pure (idx, some (d : FilePath))
    | _, _ => throw <| .userError "run needs one of --base-index and --base-dir"
  IO.ofExcept <| checkSides base headTc headPkgs
  let (sel, tSel) ← timed <| select base headSp
  -- The summary, as `baseview.py list` printed it.
  let mut whys : Array (String × Nat) := #[]
  for s in sel do
    match whys.findIdx? (·.1 == s.why) with
    | some i => whys := whys.modify i fun (w, n) => (w, n + 1)
    | none => whys := whys.push (s.why, 1)
  say s!"selected {sel.size} of the base's modules, whose olean files differ from the head's or \
    which the head lacks, in {secs tSel}:"
  for (w, n) in whys.qsort fun a b => a.2 > b.2 || (a.2 == b.2 && a.1 < b.1) do
    IO.eprintln s!"  {n}\t{w}"
  IO.FS.createDirAll work
  IO.FS.writeFile (work / "selection.tsv") (renderSelection sel)
  let baseSp ← match baseDir? with
    | some d => buildSearchPath d
    | none => do
      for d in [work / "ltar", work / "base"] do
        if ← d.pathExists then IO.FS.removeDirAll d
      let archives ← sel.mapM fun s => match s.entry.archive with
        | some a => pure a
        | none => throw <| .userError s!"the index names no archive for {s.entry.module}"
      let (f, tFetch) ← timed <| fetch profile.cacheUrl work archives
      let ((), tUnpack) ← timed <| unpack f.files (work / "base")
      say s!"{archives.size} archives, {mb f.bytes}: {f.fromCache} from the cache's directory, \
        {f.downloaded} downloaded, in {secs tFetch}; unpacked in {secs tUnpack}"
      buildSearchPath (work / "base")
  let (arts, tCheck) ← timed <| baseArtifacts sel baseSp
  say s!"the base's files checked against the index in {secs tCheck}"
  let (head, tHead) ← timed <| importSide profile.roots
  say s!"the head: {envSummary head}, imported in {secs tHead}"
  let (view, tView) ← timed <| importSide profile.roots arts
  say s!"the base view: {envSummary view}, imported in {secs tView}"
  say s!"modules under the roots only on the base: \
    {listSome (modulesOnly profile.roots view head)}; only at the head: \
    {listSome (modulesOnly profile.roots head view)}"
  return 0

def main (args : List String) : IO UInt32 := do
  try
    match args with
    | "index" :: rest => index rest
    | "run" :: rest => run rest
    | ["--help"] | ["-h"] => IO.println usage; return 0
    | _ => IO.eprintln usage; return 2
  catch e =>
    IO.eprintln s!"apidiff: {e}"
    return 1

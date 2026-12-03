import ApiDiff
import ApiDiffRender

/-!
    apidiff index LOOKUP [--out FILE] [--profile FILE]
    apidiff run [--base-commit REV] [--base-index FILE | --base-dir DIR] [--changed FILE]
                [--out DELTA] [--all-modules] [--profile FILE] [--work DIR]
    apidiff explain NAME [run's options but --out]

Run from a project checkout with its head's oleans, under `lake env`, so that the search path is
the checkout's:

```
lake --dir path/to/apidiff build
lake env path/to/apidiff/.lake/build/bin/apidiff run --base-commit REV
```

* `index` writes the checkout's index (`ApiDiff.Index`): its toolchain, its dependencies'
  revisions, and for each module that LOOKUP, the output of `lake exe cache lookup Mathlib
  'Mathlib.+'`, lists, its archive's name and its olean files' Lake hashes. To standard output,
  or FILE. LOOKUP must list the profile's roots: without them, the base view would import the
  head's `Mathlib.olean`, and with it the head's list of modules.
* `run` reads both sides (`ApiDiff.Base`): the head's environment from the checkout's build, and
  the base view, from the head's build and the base's own files of the modules whose olean files
  differ. With `--base-index`, the base is the commit whose index FILE is, and its files come
  from Cache's archives; with `--base-dir`, from the project built in DIR; with neither, from
  commit REV of `--base-commit`, whose index it makes from REV's source in git and Cache's
  archives (`ApiDiff.Commit`) and writes to `WORK/base.idx`. Then it compares them
  (`ApiDiff.Analysis.analyse`), with the profile's features, and prints the delta as text, or
  writes it as JSON to DELTA (`-` for standard output) for `apidiff-render`.
  * Only the declarations of the selected modules, and of modules that one side lacks, are
    compared: every other module is the same bytes on both sides. `--all-modules` compares every
    declaration, which can only give the same delta, more slowly.
  * Whether a module's file is in the diff comes from `--changed FILE`, the diff's paths one a
    line, or else from `git diff --name-only REV HEAD` with `--base-commit REV`. Without either,
    the delta says it is not known, and the comment links into the diff as for a file in it.
  It also writes `WORK/selection.tsv`, the modules whose files are the base's and why, and says
  on standard error what it selected, fetched, imported and compared.
* `explain` runs as `run` does, and prints what each side's environment says of NAME, a
  declaration or a module, and which step made each link and item that lists it, names it or
  carries it.

The profile is `profiles/mathlib.toml` beside the package, unless `--profile` names one. WORK is
`.lake/apidiff` in the checkout unless `--work` names it; `run` empties its `ltar/` and `base/`
first.

Exits 0 on success, 1 if a side cannot be read or compared, and 2 on a bad command line.
-/

open Lean System ApiDiff

def usage : String := "\n".intercalate [
  "usage: apidiff index LOOKUP [--out FILE] [--profile FILE]",
  "       apidiff run [--base-commit REV] [--base-index FILE | --base-dir DIR] [--changed FILE]",
  "                   [--out DELTA] [--all-modules] [--profile FILE] [--work DIR]",
  "       apidiff explain NAME [run's options but --out]"]

/-- The command line's options, `--name value` each or a flag from `flags` (whose value is
empty), and its other words. -/
def parseOpts (known : List String) (flags : List String := []) :
    List String → Except String (Array String × Array (String × String))
  | [] => pure (#[], #[])
  | a :: rest =>
    if a.startsWith "--" then
      if flags.contains a then do
        let (ws, m) ← parseOpts known flags rest
        if m.any (·.1 == a) then throw s!"{a} is given twice"
        pure (ws, #[(a, "")] ++ m)
      else if !known.contains a then throw s!"no option {a}" else
      match rest with
      | v :: rest => do
        let (ws, m) ← parseOpts known flags rest
        if m.any (·.1 == a) then throw s!"{a} is given twice"
        pure (ws, #[(a, v)] ++ m)
      | [] => throw s!"{a} takes a value"
    else do
      let (ws, m) ← parseOpts known flags rest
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

/-- The features a profile can name, each made fresh for one analysis. -/
def features : Array (String × IO Analysis.Feature) := #[("names", Features.Names.make)]

/-- The profile `--profile` names, or `profiles/mathlib.toml` beside the package. -/
def loadProfile (opts : Array (String × String)) : IO Profile := do
  Profile.load (known := features.map (·.1)) <| ← match opt? opts "--profile" with
    | some p => pure (p : FilePath)
    | none => defaultProfile

def index (args : List String) : IO UInt32 := do
  let (ws, opts) ← match parseOpts ["--out", "--profile"] [] args with
    | .ok r => pure r
    | .error e => return ← badUsage e
  let #[lookup] := ws | badUsage "index takes one LOOKUP file"
  let profile ← loadProfile opts
  initSearchPath (← findSysroot)
  let entries := parseLookup (← IO.FS.readFile lookup)
  if entries.isEmpty then throw <| .userError s!"{lookup} lists no module's archive"
  -- Without a root's own module, the base view would import the head's, and with it the head's
  -- list of modules.
  for r in profile.roots do
    unless entries.any (·.1 == r) do
      throw <| .userError s!"{lookup} does not list {r}: run `lake exe cache lookup {r} \
        '{r}.+'`"
  let idx ← Index.ofLookup (← searchPathRef.get) entries
  match opt? opts "--out" with
  | some f => IO.FS.writeFile f idx.render; say s!"{idx.entries.size} modules in {f}"
  | none => IO.print idx.render
  return 0


/-- What `run` and `explain` read: both sides, compared. -/
structure Compared where
  profile : Profile
  base : Side
  head : Side
  /-- The modules whose files are the base's, and why. -/
  selected : Array Selected
  delta : Analysis.Delta

/-- The diff's files, from `--changed`, or else from the base commit `rev`, if either is given. -/
def changedFiles (opts : Array (String × String)) (rev : Option String) :
    IO (Option (Std.HashSet String)) := do
  let lines ← match opt? opts "--changed", rev with
    | some f, _ => pure ((← IO.FS.readFile f).splitOn "\n")
    | none, some rev => do
      let r ← IO.Process.output { cmd := "git", args := #["diff", "--no-renames", "--name-only",
        rev, "HEAD"] }
      unless r.exitCode == 0 do
        throw <| .userError s!"git diff --name-only {rev} HEAD exited {r.exitCode}: \
          {trimWs r.stderr}"
      pure (r.stdout.splitOn "\n")
    | none, none => return none
  return some <| lines.foldl (init := {}) fun s l => let l := trimWs l; if l.isEmpty then s else s.insert l

/-- Reads both sides, as `run` describes, and compares them. -/
def compare (opts : Array (String × String)) : IO Compared := do
  let profile ← loadProfile opts
  let work : FilePath := (opt? opts "--work").getD ((".lake" : FilePath) / "apidiff").toString
  let rev ← (opt? opts "--base-commit").mapM resolveCommit
  let changed ← changedFiles opts rev
  initSearchPath (← findSysroot)
  let headSp ← searchPathRef.get
  let (headTc, headPkgs) ← readProject "."
  -- Where the base's files are, if they are already on disk: a build directory, or the archives
  -- that `Index.ofCommit` unpacked. Otherwise they are fetched below.
  let (base, baseDir?) ← match opt? opts "--base-index", opt? opts "--base-dir",
      opt? opts "--base-commit" with
    | some f, none, _ => do
      let idx ← IO.ofExcept <| (Index.parse (← IO.FS.readFile f)).mapError (s!"{f}: " ++ ·)
      say s!"the base: {f}, {idx.entries.size} modules, {idx.toolchain}"
      pure (idx, none)
    | none, some d, _ => do
      let idx ← Index.ofBuildDir d
      say s!"the base: {d}, {idx.entries.size} modules, {idx.toolchain}"
      pure (idx, some (d : FilePath))
    | none, none, some _ => do
      let some rev := rev | unreachable!
      IO.FS.createDirAll work
      let c ← Index.ofCommit rev profile.roots profile.cacheUrl work headSp headTc headPkgs
      IO.FS.writeFile (work / "base.idx") c.index.render
      say s!"the base: commit {c.commit}, {c.index.entries.size} modules, {c.index.toolchain}; \
        Cache's archive names computed for both sides in {secs c.msNames}, and the head's hashes \
        of the {c.index.entries.size - c.fetched} named alike read in {secs c.msHead}"
      say s!"{c.fetched} of the base's archives named otherwise than the head's, {mb c.bytes}: \
        {c.fromCache} from the cache's directory, {c.downloaded} downloaded, in \
        {secs c.msFetch}; unpacked in {secs c.msUnpack} and hashed in {secs c.msHash}, and the \
        {c.kept} whose files differ from the head's kept; the index: {work / "base.idx"}"
      pure (c.index, some (work / "base"))
    | _, _, _ => throw <| .userError "one of --base-commit, --base-index and --base-dir is needed"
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
  -- The modules compared: those selected, and any the base's index lacks, which only the head can
  -- have. Every other module is the same bytes on both sides. Known before either import, so
  -- that each side is read straight after its own import: read after the other's, its pages had
  -- been paged out, and the pass over its constants took 37 s rather than 1 s on the laptop.
  let all := (opt? opts "--all-modules").isSome
  let selected : NameSet := sel.foldl (·.insert ·.entry.module) {}
  let indexed : NameSet := base.entries.foldl (·.insert ·.module) {}
  let compared (m : Name) : Bool := all || selected.contains m || !indexed.contains m
  let (headEnv, tHead) ← timed <| importSide profile.roots
  let (headSide, tReadH) ← timed <| Side.read "head" headEnv profile.roots compared
  say s!"the head: {envSummary headEnv}, imported in {secs tHead}; {headSide.decls.size} of its \
    {headSide.count} declarations read in {secs tReadH}"
  let (view, tView) ← timed <| importSide profile.roots arts
  let (baseSide, tReadB) ← timed <| Side.read "base" view profile.roots compared
  say s!"the base view: {envSummary view}, imported in {secs tView}; {baseSide.decls.size} of \
    its {baseSide.count} declarations read in {secs tReadB}"
  let onlyBase := modulesOnly profile.roots view headEnv
  let onlyHead := modulesOnly profile.roots headEnv view
  say s!"modules under the roots only on the base: {listSome onlyBase}; only at the head: \
    {listSome onlyHead}"
  -- A module on one side only is compared. The index explains it, unless the head's build holds
  -- a module that its roots no longer import, or the base's index one the base did not import.
  let late := (onlyBase ++ onlyHead).filter (!compared ·)
  let (baseSide, headSide) ← if late.isEmpty then pure (baseSide, headSide) else do
    say s!"{late.size} modules on one side only were not selected, such as {late[0]!}: reading \
      both sides again"
    let more : NameSet := late.foldl (·.insert ·) {}
    let compared (m : Name) : Bool := compared m || more.contains m
    pure (← Side.read "base" view profile.roots compared,
          ← Side.read "head" headEnv profile.roots compared)
  let unindexed := (onlyHead.filter (!indexed.contains ·)).size + late.size
  say s!"compared {baseSide.decls.size} of the base's {baseSide.count} declarations and \
    {headSide.decls.size} of the head's {headSide.count}: {if all then "every module's" else
    s!"those of the {sel.size} modules selected and the {unindexed} more on one side only"}"
  for side in [baseSide, headSide] do
    for (ext, fs) in fedBy do
      if side.counts.any (fun (e, n) => e == ext && n == 0) then
        say s!"warning: {ext} read as empty on the {side.label}; leaving out \
          {", ".intercalate fs.toList}"
  let feats ← profile.features.mapM fun f => match features.find? (·.1 == f) with
    | some (_, make) => make
    | none => throw <| .userError s!"no feature {f}"
  let (delta, tAnalyse) ← timed <|
    Analysis.analyse baseSide headSide profile.roots feats profile changed
  say s!"{delta.items.size} items in {delta.classes.size} classes, analysed in {secs tAnalyse}"
  return { profile, base := baseSide, head := headSide, selected := sel, delta }

/-- What is wrong with the options that name the base, if anything. -/
def baseUsage (opts : Array (String × String)) : Option String :=
  let index := (opt? opts "--base-index").isSome
  let dir := (opt? opts "--base-dir").isSome
  if index && dir then some "takes one of --base-index and --base-dir"
  else if !index && !dir && (opt? opts "--base-commit").isNone then
    some "needs --base-commit, --base-index or --base-dir"
  else none

def runOpts : List String :=
  ["--base-index", "--base-dir", "--profile", "--work", "--changed", "--base-commit"]

def run (args : List String) : IO UInt32 := do
  let (ws, opts) ← match parseOpts ("--out" :: runOpts) ["--all-modules"] args with
    | .ok r => pure r
    | .error e => return ← badUsage e
  unless ws.isEmpty do return ← badUsage s!"run takes no {ws[0]!}"
  if let some e := baseUsage opts then return ← badUsage s!"run {e}"
  let c ← compare opts
  let json := c.delta.toJ.render
  match opt? opts "--out" with
  | some "-" => IO.print json
  | some f => IO.FS.writeFile f json; say s!"the delta: {f}, {mb json.utf8ByteSize}"
  | none =>
    match Render.renderDelta {} json.toUTF8 with
    | .ok text => IO.print text
    | .error e => throw <| .userError s!"the delta: {e}"
  return 0

/-- A declaration's or a module's name, as written: `«»` quotes a component. -/
def parseName (s : String) : Name :=
  (Syntax.decodeNameLit ("`" ++ s)).getD s.toName

/-- What a side says of `s`, as a row, and whether the side has it. -/
def describe (c : Compared) (side : Side) (s : String) : IO (String × Bool) := do
  let n := parseName s
  let row (kvs : Array (String × J)) : String := J.writeLine "" (.obj kvs)
  if let some m := side.modules[s]? then
    let sel := c.selected.find? (·.entry.module == m)
    return (row #[("mod", .str s), ("file", .str (Analysis.modulePath m))] ++
      match sel with
      | some x => s!"  (selected: {x.why})"
      | none => "  (not selected: its olean files are the same on both sides, or it is new)", true)
  match ← side.lookup c.profile.roots n with
  | some d =>
    let kvs : Array (String × J) := #[("n", .str s), ("k", .str d.kind), ("m", .str d.module)] ++
      (if d.rs then #[("rs", .bool true)] else #[]) ++
      (match d.line with | some l => #[("l", Analysis.num l)] | none => #[])
    return (row kvs ++ (if side.decls.contains s then "" else
      "  (not compared: its module's olean files are the same on both sides)"), true)
  | none =>
    return (if side.env.contains n then "a constant that does not count (private, unsafe, an \
      internal detail, or outside the roots)" else "no declaration or module", false)

def explain (args : List String) : IO UInt32 := do
  let (ws, opts) ← match parseOpts runOpts ["--all-modules"] args with
    | .ok r => pure r
    | .error e => return ← badUsage e
  let #[name] := ws | badUsage "explain takes one NAME"
  if let some e := baseUsage opts then return ← badUsage s!"explain {e}"
  let c ← compare opts
  let d := c.delta
  let (b, onBase) ← describe c c.base name
  let (h, onHead) ← describe c c.head name
  let mut out := #[s!"base: {b}", s!"head: {h}", s!"compared on: {", ".intercalate d.fields.toList}"]
  for lk in d.links do
    if lk.base == name || lk.head == name then
      let data := if lk.data.isEmpty then "" else s!" {J.writeLine "" (.obj lk.data)}"
      out := out.push s!"link {lk.kind}: {lk.base} → {lk.head}{data}  (by {lk.by_})"
  let before := out.size
  for it in d.items do
    let what := s!"[{it.cls}] {it.name}"
    if it.name == name then
      let view : Render.Item := {
        cls := it.cls
        name := it.name
        data := it.data
        refs := it.refs
        children := it.children
        under := it.under
        module := it.module }
      let note := Render.note view
      let mut line := s!"listed in {what}" ++ (if note.isEmpty then "" else s!": {note}")
      if let some u := it.under then line := line ++ s!", folded under {u} ({it.fold.getD ""})"
      out := out.push s!"{line}  (by {it.by_})"
      for f in it.findings do
        out := out.push s!"    finding {f.code} {J.writeLine "" (.obj f.data)}: \
          {f.severity}"
    if it.refs.contains name then out := out.push s!"named by {what}  (by {it.by_})"
    for (rel, ns) in it.children do
      if ns.contains name then out := out.push s!"carried by {what}, as `{rel}`  (by {it.by_})"
  if out.size == before && onBase && onHead then
    out := out.push "nothing lists it: the same on both sides, on the fields compared"
  IO.println ("\n".intercalate out.toList)
  return 0

def main (args : List String) : IO UInt32 := do
  try
    match args with
    | "index" :: rest => index rest
    | "run" :: rest => run rest
    | "explain" :: rest => explain rest
    | ["--help"] | ["-h"] => IO.println usage; return 0
    | _ => IO.eprintln usage; return 2
  catch e =>
    IO.eprintln s!"apidiff: {e}"
    return 1

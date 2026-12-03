import Lean.Environment
import ApiDiff.Index

/-!
# Both sides: the head's environment and the base view

The head is imported from its build. The base is imported as the **base view**: from the head's
build, and from the base's own files for every module any of whose three olean files differ
from the head's, or which the head lacks. A module whose files have the same Lake hashes on both
sides is the same bytes on both sides, so the head's build stands in for the base's there, and
`importModules`, given the base's files for the rest (`arts`), builds the base's own
environment. No checkout or build of the base is needed: only its index and Cache's archives of
the selected modules, or a build directory.

1. **Selection** compares the index with the Lake hashes beside the head's oleans.
2. **Fetching** takes each selected module's archive from `MATHLIB_CACHE_DIR` if it is there, and
   otherwise downloads them all with one `curl`, from the profile's URL. Lean has no HTTP client
   of its own; `curl` and the toolchain's `leantar`, which unpacks them, are on every runner.
3. **Checking:** each unpacked file must have the Lake hash the index gives it, which catches a
   stale index or a wrong archive before the import.
4. **The imports,** of the profile's roots, at the private level with `loadExts := false`, as the
   dumper imports. The private level gives each constant's kind as declared, where the public
   `.olean` exports a theorem as an axiom. No extension's import hook runs over the base's
   entries with the head's code: a feature loads only the extensions it reads.
-/

namespace ApiDiff

open Lean System

/-- A module whose base files must be the base's own. -/
structure Selected where
  entry : Entry
  /-- The files whose hashes differ from the head's (`oleanParts`), or none if the head lacks
  the module. -/
  differ : Array String
  headLacks : Bool

/-- Why a module was selected, as `selection.tsv` and the summary say it. -/
def Selected.why (s : Selected) : String :=
  if s.headLacks then "the head lacks it" else ", ".intercalate (s.differ.toList.map ("." ++ ·))

/-- Stops if the head's Lean cannot read the base's oleans, or if a dependency differs. The
index lists the project's own modules only, so a dependency's modules would be read from the
head's build. -/
def checkSides (base : Index) (headToolchain : String) (headPkgs : Array (String × String)) :
    Except String Unit := do
  unless base.toolchain == headToolchain do
    throw s!"the base was built with {base.toolchain} and the head with {headToolchain}: the \
      head's Lean cannot read the base's oleans (a toolchain bump is not handled yet)"
  let names := (base.packages.map (·.1) ++ headPkgs.map (·.1)).qsort (· < ·)
  for n in names do
    let b := base.packages.find? (·.1 == n) |>.map (·.2)
    let h := headPkgs.find? (·.1 == n) |>.map (·.2)
    unless b == h do
      throw s!"the dependency {n} is at {b.getD "nothing"} on the base and {h.getD "nothing"} \
        at the head: the base view would read the head's (a dependency bump is not handled yet)"

/-- `f` on each of `xs`, in parallel, in chunks: for many small reads, such as a module's three
hashes. -/
def mapChunked (xs : Array α) (f : α → IO β) (chunk : Nat := 256) : IO (Array β) := do
  let tasks ← (List.range ((xs.size + chunk - 1) / chunk)).toArray.mapM fun c =>
    IO.asTask (xs[c * chunk : min xs.size ((c + 1) * chunk)].toArray.mapM f)
  tasks.foldlM (init := #[]) fun acc t => return acc ++ (← IO.ofExcept t.get)

/-- The modules of the index whose base files must be the base's own: those any of whose olean
files differ from the head's, found on `head` as the import finds them, or which the head
lacks. -/
def select (base : Index) (head : Lean.SearchPath) : IO (Array Selected) := do
  let find ← oleanFinder head
  let mut found := #[]
  for e in base.entries do
    found := found.push (e, ← find e.module)
  let sel ← mapChunked found fun (e, olean?) => do
    let some olean := olean? | return some { entry := e, differ := #[], headLacks := true }
    let h ← moduleHashes olean
    let differ := (List.range oleanParts.size).toArray.filterMap fun i =>
      if h[i]! != e.hashes[i]! then some oleanParts[i]! else none
    return if differ.isEmpty then none else some { entry := e, differ, headLacks := false }
  return sel.filterMap id

/-- `selection.tsv`: each selected module, its archive and why it was selected. -/
def renderSelection (sel : Array Selected) : String :=
  "".intercalate <| sel.toList.map fun s =>
    s!"{moduleString s.entry.module}\t{s.entry.archive.getD "-"}\t{s.why}\n"

/-- Cache's directory of archives, as `lake exe cache` finds it. -/
def cacheDir : IO FilePath := do
  if let some d ← IO.getEnv "MATHLIB_CACHE_DIR" then
    unless d.isEmpty do return d
  if let some d ← IO.getEnv "XDG_CACHE_HOME" then
    unless d.isEmpty do return (d : FilePath) / "mathlib"
  if let some h ← IO.getEnv "HOME" then
    unless h.isEmpty do return (h : FilePath) / ".cache" / "mathlib"
  return ".cache"

/-- A string quoted for a `curl` config file. -/
def curlQuote (s : String) : String :=
  "\"" ++ String.ofList (s.toList.flatMap fun c =>
    if c == '"' || c == '\\' then ['\\', c] else [c]) ++ "\""

structure Fetched where
  /-- Each archive's file, in the order asked for. -/
  files : Array FilePath
  fromCache : Nat
  downloaded : Nat
  bytes : Nat

/-- Each archive, from `MATHLIB_CACHE_DIR` if it is there, and otherwise downloaded into
`work/ltar` from `url/NAME.ltar`, all in one `curl`. Nothing is written to Cache's directory. -/
def fetch (url : String) (work : FilePath) (archives : Array String) : IO Fetched := do
  let cache ← cacheDir
  let dl := work / "ltar"
  IO.FS.createDirAll dl
  let mut files := #[]
  let mut todo : Array String := #[]
  let mut cfg := ""
  for a in archives do
    let c := cache / s!"{a}.ltar"
    if ← c.pathExists then
      files := files.push c
    else
      let o := dl / s!"{a}.ltar"
      files := files.push o
      unless todo.contains a do
        todo := todo.push a
        cfg := cfg ++
          s!"url = {curlQuote s!"{url}/{a}.ltar"}\noutput = {curlQuote o.toString}\n"
  if !todo.isEmpty then
    let cfgFile := work / "fetch.cfg"
    IO.FS.writeFile cfgFile cfg
    -- Not `--fail`: with `--parallel`, curl 8.7.1 (macOS's) stops at the first 404 and hangs.
    -- Each transfer's status is written instead, and any but 200 is a missing archive, whose
    -- file then holds the server's error.
    let r ← IO.Process.output { cmd := "curl", args := #["--silent", "--show-error",
      "--location", "--retry", "3", "--parallel", "--parallel-max", "32", "--config",
      cfgFile.toString, "--write-out", "%{http_code} %{filename_effective}\n"] }
    let mut ok : Std.HashSet String := {}
    for line in r.stdout.splitOn "\n" do
      if line.startsWith "200 " then ok := ok.insert (String.ofList (line.toList.drop 4))
    let mut missing := #[]
    for a in todo do
      let o := dl / s!"{a}.ltar"
      unless ok.contains o.toString && (← o.pathExists) do
        missing := missing.push a
        if ← o.pathExists then IO.FS.removeFile o
    unless missing.isEmpty do
      let some first := missing[0]? | unreachable!
      throw <| .userError s!"{missing.size} of the base's archives could not be fetched from \
        {url}, such as {first}.ltar (curl exited {r.exitCode}{
          if r.stderr.isEmpty then "" else s!": {trimWs r.stderr}"})"
    if r.exitCode != 0 then
      throw <| .userError s!"curl exited {r.exitCode}: {trimWs r.stderr}"
  let mut bytes := 0
  for f in files do
    bytes := bytes + (← f.metadata).byteSize.toNat
  return { files, fromCache := archives.size - todo.size, downloaded := todo.size, bytes }

/-- Unpacks the archives into `dest` with the toolchain's `leantar`, as `lake exe cache get`
does. -/
def unpack (archives : Array FilePath) (dest : FilePath) : IO Unit := do
  IO.FS.createDirAll dest
  if archives.isEmpty then return
  let leantar := (← findSysroot) / "bin" / "leantar"
  let child ← IO.Process.spawn {
    cmd := leantar.toString
    args := #["-x", "-f", "-C", dest.toString, "-"]
    stdin := .piped }
  let (stdin, child) ← child.takeStdin
  stdin.putStr <| "".intercalate (archives.toList.map (·.toString ++ "\n"))
  stdin.flush
  let code ← child.wait
  unless code == 0 do
    throw <| .userError s!"leantar exited {code} unpacking the base's archives"

/-- Where a build directory's modules are, its own and its dependencies'. -/
def buildSearchPath (root : FilePath) : IO Lean.SearchPath := do
  let mut sp := [libDir root]
  let pkgs := root / ".lake" / "packages"
  if ← pkgs.isDir then
    for d in (← pkgs.readDir).qsort (·.fileName < ·.fileName) do
      sp := sp ++ [libDir d.path]
  sp.filterM (·.isDir)

/-- The Lake hashes of the files of the module whose `.olean` is `olean`, computed from the files
themselves, not read from Lake's `.hash` files. -/
def fileHashes (olean : FilePath) : IO (Array (Option String)) :=
  (List.range oleanParts.size).toArray.mapM fun i => do
    let f := partFile olean i
    if ← f.pathExists then return some (← Lake.computeBinFileHash f).hex else return none

/-- The base's files of each selected module, found on `base` and checked against the index, as
`importModules` takes them. -/
def baseArtifacts (sel : Array Selected) (base : Lean.SearchPath) :
    IO (NameMap ImportArtifacts) := do
  let find ← oleanFinder base
  let mut arts := {}
  for s in sel do
    let m := s.entry.module
    let some olean ← find m
      | throw <| .userError s!"the base's archive for {m} holds no .olean"
    let got ← fileHashes olean
    unless got == s.entry.hashes do
      throw <| .userError s!"the base's files for {m} are not those the index names (a stale \
        index, or the wrong archive): {got} where the index has {s.entry.hashes}"
    -- `ImportArtifacts` reads a prefix of these.
    let mut oleans := #[]
    for i in [0:oleanParts.size] do
      let f := partFile olean i
      unless ← f.pathExists do break
      oleans := oleans.push f
    let ir ← #[olean.withExtension "ir.sig", olean.withExtension "ir"].filterM (·.pathExists)
    arts := arts.insert m (.ofArrays #[oleans, ir])
  return arts

/-- One side's environment: the roots, at the private level with no extension's import hook run.
The environment is never freed, since the process ends with the analysis. -/
def importSide (roots : Array Name) (arts : NameMap ImportArtifacts := {}) : IO Environment :=
  importModules (roots.map ({ module := · })) {} (trustLevel := 1024) (leakEnv := true)
    (loadExts := false) (level := .private) (arts := arts)

end ApiDiff

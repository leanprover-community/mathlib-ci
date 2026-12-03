import Lean.Elab.ParseImportsFast
import ApiDiff.Base

/-!
# A base from a commit, without an index

`apidiff run --base-commit REV`, given no index and no build directory, makes the base's index
itself, from REV's source in git and Cache's archives, without checking REV out:

1. **Cache's archive names** for each module of the base and of the head, computed from their
   sources as `lake exe cache` computes them (`Cache/Hashing.lean` in mathlib4, the same since
   mathlib4 #25639): the base's own modules from REV's tree in git, read with one
   `git cat-file --batch`; the head's from the checkout; the dependencies' from the checkout's
   `LEAN_SRC_PATH`, since they must be at the same revisions on both sides. `cache lookup`
   cannot give the base's names: it reads each archive's comment with `leantar`, so the
   archives must already be in Cache's directory.
2. **The base's hashes.** A module whose archive has the same name on both sides, and whose
   files the head's build has, has the same files on both sides, so the head's Lake hashes are
   the base's. Every other module's archive is fetched (`fetch`), unpacked a chunk at a time,
   and its files hashed; those whose files differ from the head's are unpacked into
   `WORK/base`.
3. **The index** is then what `apidiff index` would have written at REV, with the roots' own
   modules too. `run` goes on as with `--base-index`, with the selected modules' files already
   unpacked, and writes the index to `WORK/base.idx`.

The cost is the fetching: a PR that changes a module low in the import graph renames every
archive downstream of it, and each of those is fetched to learn whether its files changed.
-/

namespace ApiDiff

open Lean System

/-- Runs `git` in the current directory, and returns its standard output. -/
def git (args : Array String) : IO String := do
  let r ← IO.Process.output { cmd := "git", args }
  unless r.exitCode == 0 do
    throw <| .userError s!"git {" ".intercalate args.toList} exited {r.exitCode}: \
      {trimWs r.stderr}"
  return r.stdout

/-- The commit that `rev` names, in full. -/
def resolveCommit (rev : String) : IO String := do
  let r ← IO.Process.output
    { cmd := "git", args := #["rev-parse", "--verify", "--quiet", rev ++ "^{commit}"] }
  unless r.exitCode == 0 do
    throw <| .userError s!"{rev} is not a commit in this repository: fetch it first"
  return trimWs r.stdout

/-- The blobs at `paths` in commit `rev`, each `/`-separated from the repository's root, with
their object ids. A path names a file or a directory, which is listed in full. -/
def gitTree (rev : String) (paths : Array String) : IO (Array (String × String)) := do
  let out ← git (#["ls-tree", "-r", "-z", "--full-tree", rev, "--"] ++ paths)
  let mut blobs := #[]
  for entry in out.splitOn "\x00" do
    -- `MODE TYPE OID\tPATH`
    let [info, path] := entry.splitOn "\t" | continue
    let [_, "blob", oid] := info.splitOn " " | continue
    blobs := blobs.push (path, oid)
  return blobs

/-- Exactly `n` bytes from `h`. -/
partial def readExactly (h : IO.FS.Handle) (n : Nat) (acc : ByteArray := .empty) :
    IO ByteArray := do
  if n ≤ acc.size then return acc
  let b ← h.read (n - acc.size).toUSize
  if b.isEmpty then throw <| .userError "git cat-file's output ended early"
  readExactly h n (acc ++ b)

/-- The objects `oids`, read with one `git cat-file --batch`, one at a time, as UTF-8 text. -/
def readBlobs (oids : Array String) : IO (Array String) := do
  let child ← IO.Process.spawn {
    cmd := "git", args := #["cat-file", "--batch"]
    stdin := .piped, stdout := .piped, stderr := .piped }
  let err ← IO.asTask (prio := .dedicated) child.stderr.readToEnd
  let (stdin, child) ← child.takeStdin
  let mut out := #[]
  for oid in oids do
    -- `cat-file --batch` flushes after each object, so one is asked for and read at a time.
    stdin.putStr (oid ++ "\n")
    stdin.flush
    let header := trimWs (← child.stdout.getLine)
    -- Not git's standard error: git, waiting on its input, has not ended.
    let some size := (match header.splitOn " " with
      | [_, "blob", n] => n.toNat?
      | _ => none)
      | throw <| .userError s!"git cat-file, asked for {oid}: {header}"
    let bytes ← readExactly child.stdout size
    discard <| readExactly child.stdout 1
    let some text := String.fromUTF8? bytes
      | throw <| .userError s!"git cat-file: {oid} is not UTF-8 text"
    out := out.push text
  -- Closing the pipe ends `cat-file`.
  let code ← child.wait
  unless code == 0 do
    let msg := (← IO.wait err).toOption.getD ""
    throw <| .userError s!"git cat-file exited {code}: {trimWs msg}"
  return out

/-! ## Cache's archive names -/

/-- Cache's `rootHashGeneration` (`Cache/IO.lean`), which Cache bumps to rename every archive. -/
def cacheGeneration : UInt64 := 5

/-- The packages whose modules Cache hashes, by their roots (`isPartOfMathlibCache`,
`Cache/IO.lean`). An import of any other module, such as one of `Lean`'s, is left out of a
module's name. -/
def cacheRoots : Array Name := #[`Mathlib, `Batteries, `BatteriesRecycling, `Aesop, `Cli,
  `ImportGraph, `LeanSearchClient, `Plausible, `Qq, `ProofWidgets, `Archive, `Counterexamples,
  `Wanted, `MathlibTest, `Requests, `OpenAIClient, `Reap, `Canonical, `Duper, `Auto,
  `PremiseSelection, `Hammer]

/-- A module's source file, relative to its package's root and `/`-separated. -/
def sourcePath (m : Name) : String :=
  "/".intercalate (m.components.map (·.toString (escape := false))) ++ ".lean"

/-- The module whose source file is `path`, relative to its package's root. -/
def moduleOfPath (path : String) : Option Name :=
  if path.endsWith ".lean" then
    parseModule (".".intercalate ((String.ofList (path.toList.take (path.length - 5))).splitOn "/"))
  else none

/-- Where one side's sources are read. -/
structure Sources where
  /-- A file of the project, by its path from the project's root, `/`-separated. -/
  own : String → IO (Option String)
  /-- The roots of the project's own modules: every other module is a dependency's. -/
  roots : Array Name
  /-- A dependency's module's source. -/
  dep : Name → IO (Option String)

def Sources.module (s : Sources) (m : Name) : IO (Option String) :=
  if s.roots.contains m.getRoot then s.own (sourcePath m) else s.dep m

/-- Each dependency's module's source, found on `sp` as `oleanFinder` finds an `.olean`. -/
def depSources (sp : Lean.SearchPath) : IO (Name → IO (Option String)) := do
  let find ← moduleFinder sp "lean"
  return fun m => do
    let some f ← find m | return none
    return some (← IO.FS.readFile f)

/-- A hash as 16 lowercase hex digits, as Cache names an archive. -/
def hex16 (n : UInt64) : String :=
  let ds := Nat.toDigits 16 n.toNat
  String.ofList (List.replicate (16 - ds.length) '0' ++ ds)

/-- A module's hash, as Cache's `getHash` computes it: the root hash, the hash of its source
file's path, of its contents with `\r\n` read as `\n`, and of each of its imports that Cache
hashes, in their order. `none` where its source, or an import's, is missing. -/
partial def cacheHash (src : Sources) (rootHash : UInt64) (m : Name) (visiting : List Name := []) :
    StateT (Std.HashMap Name (Option UInt64)) IO (Option UInt64) := do
  if let some h := (← get)[m]? then return h
  if visiting.contains m then throw <| .userError s!"an import cycle through {m}"
  let some content ← src.module m | modify (·.insert m none); return none
  let header ← Lean.parseImports' content m.toString
  let mut importHashes := #[]
  for i in header.imports do
    unless cacheRoots.contains i.module.getRoot do continue
    let some h ← cacheHash src rootHash i.module (m :: visiting)
      | modify (·.insert m none); return none
    importHashes := importHashes.push h
  -- As Cache writes it: the path made from the module's name.
  let filePath := mkFilePath (m.components.map toString) |>.withExtension "lean"
  let pathHash := hash filePath.components
  let h := hash (rootHash :: pathHash :: hash content.crlfToLf :: importHashes.toList)
  modify (·.insert m (some h))
  return some h

/-- Cache's name for each module's archive, without `.ltar`, as `lake exe cache lookup` gives
it; `none` where a source is missing. The root hash is made from the project's `lakefile.lean`,
`lean-toolchain` and `lake-manifest.json`, so these must be there. -/
def cacheNames (src : Sources) (mods : Array Name) : IO (Array (Option String)) := do
  let mut rootFiles : List UInt64 := []
  for p in ["lakefile.lean", "lean-toolchain", "lake-manifest.json"] do
    let some s ← src.own p
      | throw <| .userError s!"no {p}: Cache's archive names are computed from it"
    rootFiles := rootFiles ++ [hash s.crlfToLf]
  let rootHash : UInt64 := hash (cacheGeneration :: rootFiles)
  let (hs, _) ← (mods.mapM fun m => cacheHash src rootHash m).run {}
  return hs.map (·.map hex16)

/-! ## The index -/

/-- How many archives are unpacked at a time to be hashed. -/
def unpackChunk : Nat := 512

/-- What `Index.ofCommit` made, and what it cost. -/
structure FromCommit where
  commit : String
  index : Index
  /-- The modules whose archives were fetched: their names differ from the head's, or the head
  has no build of them. -/
  fetched : Nat
  /-- Of those, the modules whose files differ from the head's, or which the head lacks: only
  these are kept, unpacked, in `work/base`. -/
  kept : Nat
  bytes : Nat
  fromCache : Nat
  downloaded : Nat
  msNames : Nat
  /-- Reading the head's hashes of the modules whose archives have the same names. -/
  msHead : Nat
  msFetch : Nat
  /-- Unpacking, a chunk at a time, then the modules kept. -/
  msUnpack : Nat
  /-- Hashing the unpacked files, and the head's to compare. -/
  msHash : Nat

/-- The index of commit `rev`, made as the module docstring says, with the fetched archives
unpacked into `work/base`. `headSp` is the head's search path, and `roots` the profile's. Stops
before fetching anything if the base's toolchain or a dependency differs from the head's. -/
def Index.ofCommit (rev : String) (roots : Array Name) (url : String) (work : FilePath)
    (headSp : Lean.SearchPath) (headTc : String) (headPkgs : Array (String × String)) :
    IO FromCommit := do
  let commit ← resolveCommit rev
  let t0 ← IO.monoMsNow
  let rootFiles := #["lakefile.lean", "lean-toolchain", "lake-manifest.json"]
  -- Each root's file, `Mathlib.lean`, and its directory, `Mathlib`.
  let rootPaths := roots.foldl (init := #[]) fun ps r =>
    let p := sourcePath r
    ps ++ #[p, String.ofList (p.toList.take (p.length - 5))]
  -- Only the sources and the root files: the directory can hold other files, not all of them text.
  let tree := (← gitTree commit (rootFiles ++ rootPaths)).filter fun (p, _) =>
    rootFiles.contains p || p.endsWith ".lean"
  let texts ← readBlobs (tree.map (·.2))
  let files : Std.HashMap String String :=
    (tree.zip texts).foldl (init := {}) fun m ((p, _), t) => m.insert p t
  let file (p : String) : IO String := do
    let some s := files[p]? | throw <| .userError s!"{commit} has no {p}"
    pure s
  let (toolchain, packages) ← parseProject s!"{commit}:" (← file "lean-toolchain")
    (← file "lake-manifest.json")
  IO.ofExcept <| checkSides { toolchain, packages, entries := #[] } headTc headPkgs
  -- Every module under the roots, the roots too, sorted as the index sorts them.
  let mods := (tree.filterMap fun (p, _) => do
      let m ← moduleOfPath p
      guard (roots.contains m.getRoot)
      return m).qsort (moduleString · < moduleString ·)
  let dep ← depSources (← getSrcSearchPath)
  let baseNames ← cacheNames { own := fun p => pure files[p]?, roots, dep } mods
  let headNames ← cacheNames { roots, dep, own := fun p => do
    let f : FilePath := p
    if ← f.pathExists then return some (← IO.FS.readFile f) else return none } mods
  let t1 ← IO.monoMsNow
  -- The head's files stand in for the base's where the archive's name is the same.
  let find ← oleanFinder headSp
  let mut same := #[]
  let mut todo : Array Nat := #[]
  for i in [0:mods.size] do
    let some a := baseNames[i]!
      | throw <| .userError s!"{mods[i]!} at {commit} has no archive name: its source or an \
          import's is missing"
    match ← if headNames[i]! == some a then find mods[i]! else pure none with
    | some olean => same := same.push (i, olean)
    | none => todo := todo.push i
  let headHashes ← mapChunked same fun (i, olean) => return (i, ← moduleHashes olean)
  let mut entries : Array Entry := mods.mapIdx fun i m =>
    { module := m, archive := baseNames[i]!, hashes := #[] }
  for (i, hashes) in headHashes do
    entries := entries.set! i { entries[i]! with hashes }
  let t2 ← IO.monoMsNow
  for d in [work / "ltar", work / "base"] do
    if ← d.pathExists then IO.FS.removeDirAll d
  let archives := todo.map fun i => entries[i]!.archive.getD ""
  let f ← try fetch url work archives catch e =>
    throw <| .userError s!"{e}\nThe base's archives are those mathlib4's CI uploaded for \
      {commit}. CI builds only the last commit of a bors batch, so a commit inside one has \
      none: use the batch's last commit, or a build of the base with --base-dir. If that fails \
      too, Cache may name archives otherwise than `ApiDiff/Commit.lean` computes them."
  let t3 ← IO.monoMsNow
  -- Unpacked, an archive is about 0.8 MB, mostly `.olean.private` and `.olean`: thousands of
  -- them would take GBs. So they are unpacked and hashed a chunk at a time, and only the modules
  -- whose files differ from the head's, or that the head lacks, are unpacked into `work/base`.
  let mut msUnpack := 0
  let mut differ : Array FilePath := #[]
  let tmp := work / "unpack"
  let headOleans ← todo.mapM fun i => find mods[i]!
  for c in [0:(todo.size + unpackChunk - 1) / unpackChunk] do
    let first := c * unpackChunk
    let ks := (List.range' first (min unpackChunk (todo.size - first))).toArray
    if ← tmp.pathExists then IO.FS.removeDirAll tmp
    let u0 ← IO.monoMsNow
    unpack (ks.map (f.files[·]!)) tmp
    msUnpack := msUnpack + ((← IO.monoMsNow) - u0)
    let findTmp ← oleanFinder (← buildSearchPath tmp)
    let hashed ← mapChunked ks fun k => do
      let i := todo[k]!
      let some olean ← findTmp mods[i]!
        | throw <| .userError s!"the base's archive for {mods[i]!} holds no .olean"
      let h ← fileHashes olean
      let asHead ← match headOleans[k]! with
        | some o => pure ((← moduleHashes o) == h)
        | none => pure false
      return (k, h, asHead)
    for (k, hashes, asHead) in hashed do
      entries := entries.set! todo[k]! { entries[todo[k]!]! with hashes }
      unless asHead do differ := differ.push f.files[k]!
  if ← tmp.pathExists then IO.FS.removeDirAll tmp
  let u0 ← IO.monoMsNow
  unpack differ (work / "base")
  msUnpack := msUnpack + ((← IO.monoMsNow) - u0)
  let t4 ← IO.monoMsNow
  return {
    commit, index := { toolchain, packages, entries }, fetched := todo.size
    kept := differ.size, bytes := f.bytes, fromCache := f.fromCache
    downloaded := f.downloaded, msNames := t1 - t0, msHead := t2 - t1, msFetch := t3 - t2
    msUnpack, msHash := t4 - t3 - msUnpack }

end ApiDiff

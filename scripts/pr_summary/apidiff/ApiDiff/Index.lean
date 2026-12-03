import Lean.Util.Path
import Lean.Data.Json.Parser
import Lake.Build.Trace
import Std.Data.HashMap

/-!
# A commit's index of olean hashes

The index says, for each module of a built commit, which archive Cache files it under and the
Lake hashes of its three olean files. A PR's job reads its merge base's index to know which
modules' files differ from the head's, without fetching any archive (`ApiDiff.Base`).

```
apidiff-index 1
toolchain leanprover/lean4:v4.36.0
package aesop 3d1c…
package batteries 8f2e…

Mathlib.Order.Basic	2d9d6ab99fab3900	d447746432b3ad11	efa3bdc9157cb014	4d8bac8d07ad942d
```

* **The header** names the format's version, the toolchain, which must be the head's for the
  head's Lean to read the base's oleans, and each dependency's revision in
  `lake-manifest.json`. The modules listed are the project's own, as `cache lookup Mathlib
  'Mathlib.+'` lists them, so a dependency must be at the same revision on both sides. The
  roots must be listed too: without its own `Mathlib.olean`, the base view would import the
  head's, and with it the head's list of modules.
* **A line per module,** sorted by name as strings, tab-separated: the module, its archive's
  name (16 hex digits, without `.ltar`; `-` for a build directory's), and the hashes of its
  `.olean`, `.olean.server` and `.olean.private` (16 hex digits each, `-` where there is no such
  file). All three, because a module any of whose files differ must come from the base: one
  module's files from two commits do not fit together.

`apidiff index` writes it from a checkout's build and `cache lookup`'s output, for Cache or
master's job to publish. `--base-dir` makes the same from a build directory.
-/

namespace ApiDiff

open Lean System

/-- `s` without leading and trailing whitespace. -/
def trimWs (s : String) : String :=
  let cs := s.toList.dropWhile Char.isWhitespace
  String.ofList (cs.reverse.dropWhile Char.isWhitespace).reverse

/-- Lake's form of a hash, and Cache's of an archive's name: 16 lowercase hex digits. -/
def isHex16 (s : String) : Bool :=
  s.length == 16 && s.all fun c => c.isDigit || ('a' ≤ c && c ≤ 'f')

/-- The olean files of a module, in the order `ImportArtifacts` takes them, by their extension
after the `.olean`'s stem. -/
def oleanParts : Array String := #["olean", "olean.server", "olean.private"]

/-- The file of part `i` (`oleanParts`) of the module whose `.olean` is `olean`. -/
def partFile (olean : FilePath) (i : Nat) : FilePath :=
  olean.withExtension oleanParts[i]!

/-- A module's name, as the index writes it: its components joined by dots, unescaped. -/
def moduleString (m : Name) : String :=
  ".".intercalate (m.components.map (·.toString (escape := false)))

/-- A module's name from the index. Each component must be non-empty and free of whitespace and
path separators, since the name becomes a path. -/
def parseModule (s : String) : Option Name := do
  let cs := s.splitOn "."
  guard <| cs.all fun c =>
    !c.isEmpty && c.all fun ch => !ch.isWhitespace && ch != '/' && ch != '\\' && ch != '\x00'
  return cs.foldl Name.mkStr .anonymous

/-- What the index says of one module. -/
structure Entry where
  module : Name
  /-- Cache's name for the module's archive, without `.ltar`; `none` for a build directory's. -/
  archive : Option String
  /-- The Lake hashes of the module's files, in `oleanParts`' order; `none` where there is no
  such file. -/
  hashes : Array (Option String)
  deriving Inhabited

structure Index where
  /-- `lean-toolchain`'s contents. -/
  toolchain : String
  /-- Each dependency's name and revision, from `lake-manifest.json`, sorted by name. -/
  packages : Array (String × String)
  /-- Sorted by module name as strings. -/
  entries : Array Entry
  deriving Inhabited

def Index.render (i : Index) : String := Id.run do
  let mut out := s!"apidiff-index 1\ntoolchain {i.toolchain}\n"
  for (n, r) in i.packages do
    out := out ++ s!"package {n} {r}\n"
  out := out ++ "\n"
  for e in i.entries do
    let cols := [moduleString e.module, e.archive.getD "-"] ++ e.hashes.toList.map (·.getD "-")
    out := out ++ "\t".intercalate cols ++ "\n"
  return out

private def noSpace (s : String) : Bool :=
  !s.isEmpty && s.all fun c => !c.isWhitespace

/-- Reads an index, checking every field's form, the order and that no module is listed twice. -/
def Index.parse (src : String) : Except String Index := do
  let lines := (src.splitOn "\n").toArray
  let lines := if lines.back? == some "" then lines.pop else lines
  let err {α} (i : Nat) (msg : String) : Except String α := throw s!"line {i + 1}: {msg}"
  unless lines[0]? == some "apidiff-index 1" do
    if (lines[0]?.getD "").startsWith "apidiff-index " then
      throw s!"line 1: this apidiff reads version 1 of the index, not {lines[0]!}"
    throw "line 1: not an apidiff index"
  let some tc := lines[1]? | throw "line 2: no toolchain"
  let tcWords := tc.splitOn " "
  unless tcWords.length == 2 && tcWords[0]! == "toolchain" && noSpace tcWords[1]! do
    throw "line 2: expected `toolchain NAME`"
  let mut packages := #[]
  let mut i := 2
  while h : i < lines.size do
    let line := lines[i]
    if line.isEmpty then break
    match line.splitOn " " with
    | ["package", n, r] =>
      unless noSpace n && noSpace r do err i "expected `package NAME REV`"
      if let some (p, _) := packages.back? then
        unless p < n do err i "packages must be sorted by name, each once"
      packages := packages.push (n, r)
    | _ => err i "expected `package NAME REV`, or an empty line before the modules"
    i := i + 1
  unless lines[i]? == some "" do throw "no empty line before the modules"
  i := i + 1
  let mut entries : Array Entry := #[]
  let mut last := ""
  while h : i < lines.size do
    let cols := (lines[i].splitOn "\t").toArray
    unless cols.size == 5 do err i "expected five tab-separated columns"
    let some m := parseModule cols[0]! | err i s!"not a module name: {cols[0]!}"
    unless last < cols[0]! do err i "modules must be sorted by name, each once"
    last := cols[0]!
    let archive ← match cols[1]! with
      | "-" => pure none
      | a => if isHex16 a then pure (some a) else err i s!"not an archive's name: {a}"
    let mut hashes := #[]
    for c in cols[2:] do
      if c == "-" then hashes := hashes.push none
      else if isHex16 c then hashes := hashes.push (some c)
      else err i s!"not a hash: {c}"
    if hashes[0]!.isNone then err i s!"{cols[0]!} has no .olean"
    entries := entries.push { module := m, archive, hashes }
    i := i + 1
  return { toolchain := tcWords[1]!, packages, entries }

/-- A hash as Lake's `.hash` files hold it, as 16 lowercase hex digits. A few files that Cache
unpacks hold fewer digits, without the leading zeros (2 of 52,548 in #46196's build). -/
def normalizeHash (s : String) : Option String :=
  if 0 < s.length && s.length ≤ 16 && s.all Char.isHexDigit then
    some (String.ofList (List.replicate (16 - s.length) '0') ++ s.toLower)
  else none

/-- The Lake hash of `file`: the `.hash` file Lake writes beside it, or, where there is none or
it does not hold a hash, the hash Lake would write. `none` if there is no `file`. -/
def lakeHash (file : FilePath) : IO (Option String) := do
  unless ← file.pathExists do return none
  let h : FilePath := file.toString ++ ".hash"
  if ← h.pathExists then
    if let some s := normalizeHash (trimWs (← IO.FS.readFile h)) then return some s
  return some (← Lake.computeBinFileHash file).hex

/-- The Lake hashes of the files of the module whose `.olean` is `olean`, from Lake's `.hash`
files. -/
def moduleHashes (olean : FilePath) : IO (Array (Option String)) :=
  (List.range oleanParts.size).toArray.mapM (lakeHash <| partFile olean ·)

/-- A lookup of modules' files with extension `ext` on `sp`, as the import finds `.olean`s: under
the first entry that has a directory or a file with `ext` named for the module's root, found once
per root. `none` if the file is not there. Lean's own `findWithExt` changed at v4.36.0, so the
package has its own. -/
def moduleFinder (sp : Lean.SearchPath) (ext : String) : IO (Name → IO (Option FilePath)) := do
  let cache ← IO.mkRef ({} : Std.HashMap Name (Option FilePath))
  return fun mod => do
    let r := mod.getRoot
    let root ← match (← cache.get)[r]? with
      | some root => pure root
      | none => do
        let pkg := r.toString (escape := false)
        let root ← sp.findM? fun p =>
          (p / pkg).isDir <||> ((p / pkg).addExtension ext).pathExists
        cache.modify (·.insert r root)
        pure root
    let some root := root | return none
    let f := modToFilePath root mod ext
    return if ← f.pathExists then some f else none

/-- A lookup of modules' `.olean`s on `sp`, as the import finds them (`moduleFinder`). -/
def oleanFinder (sp : Lean.SearchPath) : IO (Name → IO (Option FilePath)) :=
  moduleFinder sp "olean"

/-- The toolchain, from `lean-toolchain`'s contents, and each dependency's revision, from
`lake-manifest.json`'s, sorted by name. `dir` says where they are, for the errors. -/
def parseProject (dir : String) (toolchain manifest : String) :
    IO (String × Array (String × String)) := do
  let tc := trimWs toolchain
  let parsed : Except String (Array (String × String)) := do
    let j ← Json.parse manifest
    let ps ← j.getObjValAs? (Array Json) "packages"
    ps.mapM fun p => do
      let n ← p.getObjValAs? String "name"
      -- A path dependency has no revision; its directory stands in.
      let r := (p.getObjValAs? String "rev").toOption.getD
        s!"dir:{(p.getObjValAs? String "dir").toOption.getD "?"}"
      return (n, r)
  let pkgs ← IO.ofExcept <| parsed.mapError (s!"{dir}lake-manifest.json: " ++ ·)
  unless noSpace tc do
    throw <| .userError s!"{dir}lean-toolchain: not a toolchain"
  return (tc, pkgs.qsort (·.1 < ·.1))

/-- `lean-toolchain` and each dependency's revision in `lake-manifest.json`, in `dir`. -/
def readProject (dir : FilePath) : IO (String × Array (String × String)) := do
  parseProject (if dir == "." then "" else s!"{dir}/") (← IO.FS.readFile (dir / "lean-toolchain"))
    (← IO.FS.readFile (dir / "lake-manifest.json"))

/-- `cache lookup`'s output: each module and the name of its archive. Lines that are not
`MODULE: PATH/NAME.ltar`, such as its comments, are passed over. -/
def parseLookup (src : String) : Array (Name × String) := Id.run do
  let mut out := #[]
  for line in src.splitOn "\n" do
    let [m, path] := line.splitOn ": " | continue
    let some m := parseModule m | continue
    let file := (path.splitOn "/").getLast!
    unless file.endsWith ".ltar" do continue
    let a := String.ofList (file.toList.take (file.length - 5))
    if isHex16 a then out := out.push (m, a)
  return out

/-- The index of the checkout in the current directory, whose modules are found on `sp`: the
modules `cache lookup` listed, with their archives' names. -/
def Index.ofLookup (sp : Lean.SearchPath) (lookup : Array (Name × String)) : IO Index := do
  let (toolchain, packages) ← readProject "."
  let find ← oleanFinder sp
  let mut entries := #[]
  for (m, a) in lookup do
    let some olean ← find m
      | throw <| IO.userError
          s!"{m} has no .olean on the search path: run `lake exe cache get` first"
    entries := entries.push { module := m, archive := some a, hashes := ← moduleHashes olean }
  let sorted := entries.qsort (moduleString ·.module < moduleString ·.module)
  for i in [1:sorted.size] do
    if moduleString sorted[i - 1]!.module == moduleString sorted[i]!.module then
      throw <| IO.userError s!"{sorted[i]!.module} is listed twice"
  return { toolchain, packages, entries := sorted }

/-- Where a build directory's modules are: under its own `lib/lean`. -/
def libDir (root : FilePath) : FilePath :=
  root / ".lake" / "build" / "lib" / "lean"

/-- The index of the project built in `root`: every module with an `.olean` in its own
`lib/lean`, with no archive names. -/
def Index.ofBuildDir (root : FilePath) : IO Index := do
  let (toolchain, packages) ← readProject root
  let lib := libDir root
  unless ← lib.isDir do throw <| .userError s!"{lib} is not a directory"
  let mut entries := #[]
  for f in ← lib.walkDir do
    let s := f.toString
    unless s.endsWith ".olean" do continue
    let rel := String.ofList ((s.toList.drop (lib.toString.length + 1)).take
      (s.length - lib.toString.length - 1 - ".olean".length))
    let some m := parseModule (".".intercalate (rel.splitOn FilePath.pathSeparator.toString))
      | continue
    entries := entries.push { module := m, archive := none, hashes := ← moduleHashes f }
  let sorted := entries.qsort (moduleString ·.module < moduleString ·.module)
  return { toolchain, packages, entries := sorted }

end ApiDiff

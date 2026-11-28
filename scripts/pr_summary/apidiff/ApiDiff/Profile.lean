import Lake.Toml
import ApiDiff.Index

/-!
# The profile

What a project sets for the analysis: its roots and where its cache serves archives. It is a TOML
file, read with Lake's parser, so it needs nothing that the toolchain does not ship.
`profiles/mathlib.toml` is Mathlib's, and the default.

The features, coverage and policy join it with the engine. The renderer's settings are its own
options, not the profile's: they describe the comment, and GitHub's limits, not the project.
-/

namespace ApiDiff

open Lean System Lake

structure Profile where
  /-- The modules whose declarations are compared, with every module under them. Both sides
  import these. -/
  roots : Array Name
  /-- Where a base's archives are fetched from, by name: `URL/NAME.ltar`. -/
  cacheUrl : String

private def key (s : String) : Name := .mkSimple s

private def str (path : String) : Toml.Value → Except String String
  | .string _ s => pure s
  | _ => throw s!"{path} must be a string"

/-- Reads `path`. A key the profile does not know is an error, so that a typo is not passed
over. -/
def Profile.load (path : FilePath) : IO Profile := do
  let src ← try IO.FS.readFile path catch _ =>
    throw <| .userError s!"the profile {path} could not be read"
  let ictx := Parser.mkInputContext src path.toString
  let t ← match ← (Toml.loadToml ictx).toBaseIO with
    | .ok t => pure t
    | .error log =>
      let msgs ← log.toList.mapM (·.toString)
      throw <| .userError s!"the profile {path}:\n{"".intercalate msgs}"
  IO.ofExcept <| (do
    for k in t.keys do
      unless [key "roots", key "cache"].contains k do throw s!"unknown key {k}"
    let roots ← match t.find? (key "roots") with
      | some (.array _ vs) => vs.mapM fun v => do
          let s ← str "roots" v
          let some n := parseModule s | throw s!"roots: not a module name: {s}"
          pure n
      | some _ => throw "roots must be an array of module names"
      | none => throw "no roots"
    if roots.isEmpty then throw "no roots"
    let cache ← match t.find? (key "cache") with
      | some (.table _ c) => pure c
      | _ => throw "no [cache] table"
    for k in cache.keys do
      unless k == key "url" do throw s!"unknown key cache.{k}"
    let some u := cache.find? (key "url") | throw "no cache.url"
    let url ← str "cache.url" u
    unless ["https://", "http://", "file://"].any (url.startsWith ·) do
      throw "cache.url must be an https://, http:// or file:// URL"
    let url := if url.endsWith "/" then String.ofList (url.toList.dropLast) else url
    return { roots, cacheUrl := url } : Except String Profile)
    |>.mapError (s!"the profile {path}: " ++ ·)

end ApiDiff

import Lake.Toml
import ApiDiff.Index

/-!
# The profile

What a project sets for the analysis, read with Lake's TOML parser, so it needs nothing that the
toolchain does not ship. `profiles/mathlib.toml` is Mathlib's, and the default.

* `roots`: the modules whose declarations are compared, with every module under them.
* `features`: the features that run, in the order their steps run within a phase or slot.
* `[coverage]`: what a headline saying that nothing else changed vouches for, in the order it
  names them, each with the fields it needs compared; `api = false` for what is not part of the
  API, which only a headline saying that no API changed names.
* `[policy]`: what each finding weighs, `ignore`, `note`, `warn` or `error`, or a table with a
  `severity` and the finding's own settings. A finding it does not name is a note, so that a new
  one is seen before it is weighed.
* `[cache] url`: where a base's archives are fetched from, by name: `URL/NAME.ltar`.

The renderer's settings are its own options, not the profile's: they describe the comment, and
GitHub's limits, not the project.
-/

namespace ApiDiff

open Lean System Lake

def severities : Array String := #["ignore", "note", "warn", "error"]

/-- Something a headline can vouch for, and the fields it needs compared. -/
structure Coverage where
  what : String
  fields : Array String
  /-- False: not part of the API, so vouched for only by a headline saying that no API changed. -/
  api : Bool := true

structure Profile where
  roots : Array Name
  features : Array String
  coverage : Array Coverage := #[]
  /-- Finding code ↦ severity. -/
  policy : Array (String × String) := #[]
  cacheUrl : String

/-- A finding's severity: the profile's, or `note` for one it does not name. -/
def Profile.severity (p : Profile) (code : String) : String :=
  ((p.policy.find? (·.1 == code)).map (·.2)).getD "note"

private def key (s : String) : Name := .mkSimple s

/-- A TOML key as written: a quoted key is one component, whatever it holds. -/
private def keyString (k : Name) : String := k.toString (escape := false)

private def str (path : String) : Toml.Value → Except String String
  | .string _ s => pure s
  | _ => throw s!"{path} must be a string"

private def strings (path : String) : Toml.Value → Except String (Array String)
  | .array _ vs => vs.mapM (str path)
  | _ => throw s!"{path} must be an array of strings"

private def readCoverage (t : Toml.Table) : Except String (Array Coverage) :=
  t.items.mapM fun (k, v) => do
    let what := keyString k
    let path := s!"coverage.{what}"
    match v with
    | .table _ c =>
      for ck in c.keys do
        unless [key "fields", key "api"].contains ck do throw s!"unknown key {path}.{ck}"
      let some fs := c.find? (key "fields") | throw s!"{path} has no fields"
      let api ← match c.find? (key "api") with
        | some (.boolean _ b) => pure b
        | some _ => throw s!"{path}.api must be true or false"
        | none => pure true
      return { what, fields := ← strings path fs, api }
    | v => return { what, fields := ← strings path v }

private def readPolicy (t : Toml.Table) : Except String (Array (String × String)) :=
  t.items.mapM fun (k, v) => do
    let code := keyString k
    let sev ← match v with
      | .table _ c => match c.find? (key "severity") with
        | some s => str s!"policy.{code}.severity" s
        | none => throw s!"policy.{code} has no severity"
      | v => str s!"policy.{code}" v
    unless severities.contains sev do
      throw s!"policy.{code}: severity {sev} is not one of {", ".intercalate severities.toList}"
    return (code, sev)

/-- Reads `path`. A key the profile does not know is an error, so that a typo is not passed over;
so is a feature that `known` does not list. -/
def Profile.load (path : FilePath) (known : Array String) : IO Profile := do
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
      unless ["roots", "features", "coverage", "policy", "cache"].map key |>.contains k do
        throw s!"unknown key {k}"
    let roots ← match t.find? (key "roots") with
      | some (.array _ vs) => vs.mapM fun v => do
          let s ← str "roots" v
          let some n := parseModule s | throw s!"roots: not a module name: {s}"
          pure n
      | some _ => throw "roots must be an array of module names"
      | none => throw "no roots"
    if roots.isEmpty then throw "no roots"
    let features ← match t.find? (key "features") with
      | some v => strings "features" v
      | none => throw "no features"
    for f in features do
      unless known.contains f do
        throw s!"features: no feature {f} (there are {", ".intercalate known.toList})"
    unless features[0]? == some "names" do throw "features: names must come first"
    let coverage ← match t.find? (key "coverage") with
      | some (.table _ c) => readCoverage c
      | some _ => throw "coverage must be a table"
      | none => pure #[]
    let policy ← match t.find? (key "policy") with
      | some (.table _ c) => readPolicy c
      | some _ => throw "policy must be a table"
      | none => pure #[]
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
    return { roots, features, coverage, policy, cacheUrl := url } : Except String Profile)
    |>.mapError (s!"the profile {path}: " ++ ·)

end ApiDiff

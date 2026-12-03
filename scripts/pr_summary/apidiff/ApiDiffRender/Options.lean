import ApiDiffRender.Markdown
import ApiDiffRender.Text

/-!
# The renderer's options

What `apidiff-render` takes on its command line, and what `apidiff` will take to print text. The
options describe the comment, and GitHub's limits, not the project, so they are not read from a
profile: the defaults are Mathlib's.
-/

namespace ApiDiff.Render

inductive Format where
  | text
  | markdown
  deriving BEq

structure Options where
  format : Format := .text
  /-- The head commit, for the stamp and for links into files the diff does not show. -/
  sha : Option String := none
  repo : String := "leanprover-community/mathlib4"
  /-- Link into this PR's Files changed tab. -/
  pr : Option Nat := none
  /-- Link into the head commit's own page. -/
  commitDiff : Bool := false
  /-- The base commit, for links into its unchanged files. -/
  baseSha : Option String := none
  /-- Text: list noise in full. -/
  all : Bool := false
  layout : Layout := {}

def usage : String := "\n".intercalate [
  "usage: apidiff-render DELTA [--format text|markdown] [--sha SHA] [--repo OWNER/REPO]",
  "                      [--pr N [--base-sha SHA] | --commit-diff] [--all]",
  "                      [--max-items-per-class N] [--max-statement-diffs N]",
  "                      [--max-linked-section N]",
  "DELTA is a delta's JSON, or - for standard input. The format is text by default."]

private def nat (opt v : String) : Except String Nat :=
  if !v.isEmpty && v.all Char.isDigit then pure v.toNat! else throw s!"{opt} takes a number"

/-- The delta's path and the options, from the command line. -/
def Options.parse (args : List String) : Except String (String × Options) := do
  let rec go (args : List String) (path : Option String) (o : Options) :
      Except String (Option String × Options) := do
    match args with
    | [] => return (path, o)
    | "--all" :: rest => go rest path { o with all := true }
    | "--commit-diff" :: rest => go rest path { o with commitDiff := true }
    | opt :: rest =>
      if !opt.startsWith "--" || opt == "-" then
        if path.isSome then throw s!"one delta only, not also {opt}"
        go rest (some opt) o
      else
        let v :: rest := rest | throw s!"{opt} takes a value"
        match opt with
        | "--format" =>
          let f ← match v with
            | "text" => pure Format.text | "markdown" => pure .markdown
            | _ => throw "--format is text or markdown"
          go rest path { o with format := f }
        | "--sha" => go rest path { o with sha := some v }
        | "--repo" => go rest path { o with repo := v }
        | "--pr" => go rest path { o with pr := some (← nat opt v) }
        | "--base-sha" => go rest path { o with baseSha := some v }
        | "--max-items-per-class" =>
          go rest path { o with layout.maxItems := ← nat opt v }
        | "--max-statement-diffs" =>
          go rest path { o with layout.maxDiffs := ← nat opt v }
        | "--max-linked-section" =>
          go rest path { o with layout.maxLinked := ← nat opt v }
        | _ => throw s!"no option {opt}"
  let (path, o) ← go args none {}
  let some path := path | throw "a delta is needed"
  if o.pr.isSome && o.commitDiff then throw "--pr and --commit-diff do not go together"
  if o.commitDiff && (o.sha.filter (!·.isEmpty)).isNone then throw "--commit-diff needs --sha"
  return (path, o)

/-- Where names link to, if anywhere. -/
def Options.links (o : Options) : Option Links :=
  match o.pr with
  | some pr => some (Links.forPr o.repo pr o.sha o.baseSha)
  | none => if o.commitDiff then o.sha.map (Links.forCommit o.repo) else none

def Options.render (o : Options) (v : View) : String :=
  match o.format with
  | .text => renderText v o.all
  | .markdown => renderMarkdown v o.sha o.links o.layout

/-- The delta's bytes, rendered, or why they cannot be. -/
def renderDelta (o : Options) (bytes : ByteArray) : Except String String := do
  return o.render (← View.ofJson (← J.parse bytes))

end ApiDiff.Render

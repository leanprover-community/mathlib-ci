import ApiDiffRender.Styles

/-!
# The Markdown format

The body of the `#### Declarations diff (Lean)` section of mathlib's PR-summary comment, as the
Python's `render/markdown.py` writes it: the stamp and the `+N` / `−M` counts, then a one-line
*shape* with its headline, a box listing the changes that need a reviewer whatever the shape, and
the lists grouped by class, each laid out by its style.

Every string from the delta is escaped or put in code. The Python took class titles and the
shape's components from its own code; here they come from the delta, which the PR's CI job
writes, so they are escaped too. No real delta's output changes by it.
-/

namespace ApiDiff.Render

private def body (v : View) (sha : Option String) (layout : Layout) (loc : Option Sources)
    (warnLoc : Option Sources := none) : String := Id.run do
  let page : Page := { view := v, layout, loc }
  let stamp := match sha with
    | some s => s!" (commit `{String.ofList (s.toList.take 7)}`)."
    | none => "."
  let shape := shapeLabel (v.shape.map (esc ·)) v.wholeApi
  let mut out : Array String := #[
    "#### Declarations diff (Lean)", "",
    "> ✅ **Lean-aware diff** — post-build, computed from the Lean environment" ++ stamp, "",
    s!"**Shape: {shape}.** {esc (headline v) 600}", "",
    s!"* **+{v.counts.added}** new declarations",
    s!"* **−{v.counts.removed}** removed declarations", ""]
  let warns := v.flagged
  if !warns.isEmpty then
    let n := warns.size
    let cap := layout.maxItems
    let box : Page := { page with loc := warnLoc <|> loc }
    out := out ++ #["> [!WARNING]",
      s!"> **{n} change{if n != 1 then "s" else ""} need{if n == 1 then "s" else ""} a \
        reviewer's attention**",
      ">"]
    out := out ++ (warns.extract 0 cap).map fun it => "> " ++ box.line it (showFlags := true)
    if n > cap then out := out.push s!"> * _…and {n - cap} more_"
    out := out.push ""
  let mut noise : Array (ClassView × Array Item) := #[]
  for c in v.classes do
    let items := v.listed c.key
    if items.isEmpty then continue
    if c.style == "noise" then
      noise := noise.push (c, items)
      continue
    out := out ++ (if c.style == "by-module-pair" then page.moves c items
      else page.listSection c items)
  if !noise.isEmpty then out := out ++ page.noise noise
  return ("\n".intercalate out.toList).replace commentCloser commentCloserEscape

/-- The section's body. `sha` is the head commit, for the stamp. With `links`, every name links
to its line and every module to its file, or, past the layout's `maxLinked`, only the modules
do, and the names in the warning box: those are the ones a reviewer must open, and the box is
capped, so they cost at most `maxItems` links. -/
def renderMarkdown (v : View) (sha : Option String) (links : Option Links) (layout : Layout) :
    String :=
  let sha := sha.filter (!·.isEmpty)
  match links with
  | none => body v sha layout none
  | some l =>
    let every : Sources := { view := v, links := l }
    let out := body v sha layout (some every)
    if out.length > layout.maxLinked then
      body v sha layout (some { every with perDecl := false }) (some every)
    else out

end ApiDiff.Render

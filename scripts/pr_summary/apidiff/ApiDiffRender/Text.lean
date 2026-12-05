import ApiDiffRender.Phrasebook

/-!
# The text format

For a terminal, as the Python's `render/text.py` writes it: every class in full, one item a line,
with no links. Noise is cut to `noiseShown` items a class unless everything is asked for.

The delta's strings are printed as they are, but for the control characters other than tab and
newline, which a terminal would act on: each is printed as U+FFFD.
-/

namespace ApiDiff.Render

def noiseShown : Nat := 10

private def childrenNote (rel : String) (names : Array String) : String :=
  if rel == "sub" then s!"  (+{names.size} under it)"
  else if rel == "made" then s!"  (+{names.size} names Lean made for it, in the JSON)"
  else s!"  (+{names.size} {rel})"

private def textLine (it : Item) : String := Id.run do
  let n := note it
  let mut s := "    " ++ it.name ++ (if n.isEmpty then "" else s!"  [{n}]")
  if !it.flagged.isEmpty then s := s ++ "  !! " ++ flags it
  for (rel, names) in it.children do
    s := s ++ childrenNote rel names
  return s

/-- Every control character but tab and newline, as U+FFFD. -/
def inert (s : String) : String :=
  s.map fun c =>
    let n := c.toNat
    if (n < 0x20 && c != '\t' && c != '\n') || (0x7f ≤ n && n ≤ 0x9f) then '�' else c

def renderText (v : View) (everything : Bool := false) : String := Id.run do
  let c := v.counts
  let mut out : Array String := #[
    s!"base: {c.base} declarations; head: {c.head} (+{c.added} new, −{c.removed} removed)",
    s!"Shape: {shapeLabel v.shape v.wholeApi}. {headline v}"]
  for (side, files) in v.dropped do
    for (file, why) in files do
      out := out.push s!"Left out of the {side}: {file}, since {why}."
  let warns := v.flagged
  if !warns.isEmpty then
    out := out ++ #["", s!"NEEDS ATTENTION: {warns.size}"]
    out := out ++ warns.map fun it => s!"    !! {it.name}: {flags it}"
  let mut noise : Array (ClassView × Array Item) := #[]
  for cls in v.classes do
    let items := v.listed cls.key
    if items.isEmpty then continue
    if cls.style == "noise" then
      noise := noise.push (cls, items)
      continue
    out := out ++ #["", s!"{cls.title}: {items.size}"]
    out := out ++ items.map textLine
  if !noise.isEmpty then
    out := out ++ #["", "Not counted as changes:"]
    for (cls, items) in noise do
      let shown := if everything then items else items.extract 0 noiseShown
      out := out.push s!"{cls.title}: {items.size}"
      out := out ++ shown.map textLine
      if items.size > shown.size then
        out := out.push s!"    … and {items.size - shown.size} more (--all to list them)"
  return inert ("\n".intercalate out.toList ++ "\n")

end ApiDiff.Render

import ApiDiffRender.Inline
import ApiDiffRender.Links
import ApiDiffRender.Phrasebook

/-!
# Section styles

How a class's items are laid out in the Markdown, as the Python's `render/styles.py` has them.
Each class names its style, and the delta carries it.

* `list`, the default: the items, grouped by module when they span several, flagged ones and
  those with something to say first (`Item.lead`).
* `by-module-pair`: moves, grouped by the modules they move between. An item of this style has
  `from` and `to` in its data.
* `noise`: collected under "Not counted as changes", at the end.

A decoration is what an item's line says of its children: `sub`, the items folded under it. No
other relation is shown in the comment.
-/

namespace ApiDiff.Render
open Std

/-- The layout's limits. The defaults are Mathlib's: its profile's `[render]` in the Python. -/
structure Layout where
  /-- Items listed per class, and in the warning box. -/
  maxItems : Nat := 40
  /-- Statement diffs in all. -/
  maxDiffs : Nat := 10
  /-- Characters in a section with a link on every name. A link to a line costs about 140
  characters, and GitHub caps a comment at 65,536, shared with the rest of the PR summary. -/
  maxLinked : Nat := 30000

/-- Notes and warnings name up to three declarations, so they get more room than a single name,
but stay bounded: a deprecation message can end up in a note. -/
def noteLimit : Nat := 320

def underNote (names : Array String) : String :=
  let k := names.size
  s!" _(and {k} declaration{if k != 1 then "s" else ""} under it)_"

def moreInModules (k mods : Nat) : String :=
  s!"_…and {k} more in {mods} other module{if mods != 1 then "s" else ""}_"

/-- A stable sort by `lead`, which takes four values. -/
def byLead (items : Array Item) : Array Item := Id.run do
  let mut out := Array.mkEmpty items.size
  for k in [0:4] do
    for it in items do
      if it.lead == k then out := out.push it
  return out

/-- One rendering of the delta: what every section reads. -/
structure Page where
  view : View
  layout : Layout
  loc : Option Sources

namespace Page

/-- One item. `showFlags`: what the warning box says of it, in place of its note. `withNote`
false: the note is said once above the item, for every item under it. `link` false: no link,
and nothing said of its file. -/
def line (p : Page) (it : Item) (showFlags := false) (withNote := true) (link := true) :
    String := Id.run do
  let loc := if link then p.loc else none
  let url := loc.bind fun s => if it.module then s.module it.name else s.decl it.name
  let mut s := "* " ++ linked (code it.name) url
  let n := if showFlags then flags it else if withNote then note it else ""
  if !n.isEmpty then s := s ++ " — " ++ withRefs n it.refs noteLimit
  let sub := it.child "sub"
  if !sub.isEmpty then s := s ++ underNote sub
  if let some l := loc then
    if !it.module && l.unchanged it.name then s := s ++ " _(in a file this PR does not change)_"
  return s

def moduleLink (p : Page) (mod : String) : String :=
  linked (code mod) (p.loc.bind (·.module mod))

/-- Items grouped by module, each group in the order given. The modules holding flagged items
lead, then those holding items with something to say, then the rest, each in the order of their
names. -/
def byModule (p : Page) (items : Array Item) : Array (String × Array Item) := Id.run do
  let mut index : HashMap String Nat := {}
  let mut groups : Array (String × Array Item) := #[]
  for it in items do
    let m := p.view.moduleOf it.name
    match index.get? m with
    | some i => groups := groups.modify i fun (m, a) => (m, a.push it)
    | none =>
      index := index.insert m groups.size
      groups := groups.push (m, #[it])
  let key (g : String × Array Item) : Nat := g.2.foldl (fun acc it => min acc it.lead) 4
  return groups.qsort fun a b => key a < key b || (key a == key b && a.1 < b.1)

/-- At most `room` of `items`, in the order given, grouped by module when they span more than
one, and when only modules are linked, so that every module gets its link. Modules themselves
are not grouped. -/
def listing (p : Page) (items : Array Item) (room : Nat) (indent : String) : Array String :=
  Id.run do
  let mut out := #[]
  let groups := if items.size > 0 && items[0]!.module then #[] else p.byModule items
  let onlyModules := match p.loc with | some l => !l.perDecl | none => false
  if !(groups.size > 1 || (groups.size > 0 && onlyModules)) then
    for it in items.extract 0 room do out := out.push (indent ++ p.line it)
    if items.size > room then out := out.push s!"{indent}* _…and {items.size - room} more_"
    return out
  let mut left := room
  for i in [0:groups.size] do
    let (mod, its) := groups[i]!
    if left == 0 then
      let rest := (groups.extract i groups.size).foldl (fun acc g => acc + g.2.size) 0
      out := out.push (indent ++ "* " ++ moreInModules rest (groups.size - i))
      break
    out := out.push s!"{indent}* {p.moduleLink mod} ({its.size})"
    for it in its.extract 0 left do out := out.push (indent ++ "  " ++ p.line it)
    if its.size > left then out := out.push s!"{indent}  * _…and {its.size - left} more_"
    left := left - min left its.size
  return out

/-- The `list` style: at most `maxItems` of the class's items in all, flagged ones and those with
something to say first. -/
def listSection (p : Page) (c : ClassView) (items : Array Item) : Array String :=
  #[s!"<details><summary>{esc c.title} ({items.size})</summary>", ""] ++
    p.listing (byLead items) p.layout.maxItems "" ++ #["", "</details>", ""]

/-- The `by-module-pair` style: moves grouped by source and destination module. A split moves
dozens of declarations between the same two files, and one line per declaration buries that. -/
def moves (p : Page) (c : ClassView) (items : Array Item) : Array String := Id.run do
  let mut index : HashMap (String × String) Nat := {}
  let mut groups : Array ((String × String) × Array String) := #[]
  for it in items do
    let k := (((it.datum? "from").map J.pyStr).getD "", ((it.datum? "to").map J.pyStr).getD "")
    match index.get? k with
    | some i => groups := groups.modify i fun (k, a) => (k, a.push it.name)
    | none =>
      index := index.insert k groups.size
      groups := groups.push (k, #[it.name])
  -- The Python's `sorted(…, key=-len)`: stable, so ties keep their first appearance.
  let sorted := (groups.toList.mergeSort fun a b => a.2.size ≥ b.2.size).toArray
  let name (n : String) : String := match p.loc with
    | some s => linked (code n) (s.decl n)
    | none => code n
  let mut out := #[s!"<details><summary>{esc c.title} ({items.size})</summary>", ""]
  let cap := p.layout.maxItems
  for ((src, dst), names) in sorted do
    let n := names.size
    out := out.push
      s!"* {p.moduleLink src} → {p.moduleLink dst}: {n} declaration{if n != 1 then "s" else ""}"
    let shown := names.extract 0 cap
    out := out.push ("  " ++ ", ".intercalate (shown.toList.map name) ++
      (if names.size > shown.size then s!", _…and {names.size - shown.size} more_" else ""))
  return out ++ #["", "</details>", ""]

/-- The `noise` style: every such class under one heading, unlinked. -/
def noise (p : Page) (noise : Array (ClassView × Array Item)) : Array String := Id.run do
  let cap := p.layout.maxItems
  let total := noise.foldl (fun acc (_, its) => acc + its.size) 0
  let mut out := #[s!"<details><summary>Not counted as changes ({total})</summary>", ""]
  for (c, its) in noise do
    out := out ++ #[s!"**{esc c.title}** ({its.size})", ""]
    out := out ++ (its.extract 0 cap).map (p.line · (link := false))
    if its.size > cap then out := out.push s!"* _…and {its.size - cap} more_"
    out := out.push ""
  return out ++ #["</details>", ""]

end Page

end ApiDiff.Render

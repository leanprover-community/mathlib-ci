import Std.Data.HashMap
import Std.Data.HashSet
import RenderProbe.Json
import RenderProbe.Sha256

/-!
A port of `apidiff`'s Markdown rendering (`api-fingerprint/core`, `render/`), on the paths a
delta at names' fields takes: the `list`, `by-module-pair` and `noise` styles, the warning box,
the phrasebook's notes for names and its headlines, and links into a PR's Files changed tab.
It is a probe of what a renderer in Lean costs, checked by its output being the same bytes as
the Python's.

Python's `\s` and `\w` are Unicode classes. `pySpace` is `str.isspace` exactly; `pyWord` is
ASCII letters, digits and `_`, with the letter-like characters Lean allows in identifiers.
-/

namespace RenderProbe
open Std

/-! ## Inline text: `render/inline.py` -/

def pySpace (c : Char) : Bool :=
  let n := c.toNat
  c == ' ' || (9 ≤ n && n ≤ 13) || (0x1c ≤ n && n ≤ 0x1f) || n == 0x85 || n == 0xa0 ||
  n == 0x1680 || (0x2000 ≤ n && n ≤ 0x200a) || n == 0x2028 || n == 0x2029 || n == 0x202f ||
  n == 0x205f || n == 0x3000

def pyWord (c : Char) : Bool :=
  c.isAlphanum || c == '_' || Lean.isLetterLike c || Lean.isSubScriptAlnum c

/-- `re.sub(r"\s+", " ", s).strip()`. -/
def collapseWs (s : String) : String := Id.run do
  let mut out := ""
  let mut gap := false
  for c in s.toList do
    if pySpace c then
      gap := true
    else
      if gap && !out.isEmpty then out := out.push ' '
      gap := false
      out := out.push c
  return out

def esc (text : String) (limit : Nat := 160) : String := Id.run do
  let cs := (collapseWs text).toList
  let cs := if cs.length > limit then cs.take (limit - 1) ++ ['…'] else cs
  let mut out := ""
  for c in cs do
    if c == '&' then out := out ++ "&amp;"
    else if c == '<' then out := out ++ "&lt;"
    else if c == '>' then out := out ++ "&gt;"
    else out := out.push c
  return out

def code (name : String) : String := Id.run do
  let cs := name.toList.map fun c => if pySpace c then ' ' else c
  let mut run := 0
  let mut cur := 0
  for c in cs do
    if c == '`' then
      cur := cur + 1
      run := max run cur
    else
      cur := 0
  let fence := String.ofList (List.replicate (run + 1) '`')
  let pad := if run > 0 then " " else ""
  return fence ++ pad ++ String.ofList cs ++ pad ++ fence

/-- `with_refs`: escape `text`, then put the first whole occurrence of each name in `refs` in
code. The alternatives are tried longest first, at each position, as Python's regex does. -/
def withRefs (text : String) (refs : Array String) (limit : Nat := 160) : String := Id.run do
  let out := esc text limit
  let mut keys : Array String := #[]
  let mut vals : HashMap String String := {}
  for r in refs do
    if r.isEmpty then continue
    let t := esc r 1000000
    if !vals.contains t then keys := keys.push t
    vals := vals.insert t r
  if keys.isEmpty then return out
  let alts := (keys.toList.mergeSort fun x y => x.length ≥ y.length).toArray
  let altCs := alts.map (·.toList.toArray)
  let s := out.toList.toArray
  let mut res := ""
  let mut seen : HashSet String := {}
  let mut i := 0
  while i < s.size do
    let ok := i == 0 || !(pyWord s[i-1]! || s[i-1]! == '.' || s[i-1]! == '\'' || s[i-1]! == '`')
    let mut hit : Option Nat := none
    if ok then
      for k in [0:altCs.size] do
        let a := altCs[k]!
        if i + a.size ≤ s.size && (List.range a.size).all (fun j => s[i+j]! == a[j]!) then
          let e := i + a.size
          if e == s.size || !(pyWord s[e]! || s[e]! == '\'' || s[e]! == '`') then
            hit := some k
            break
    match hit with
    | some k =>
      let t := alts[k]!
      if seen.contains t then
        res := res ++ t
      else
        seen := seen.insert t
        res := res ++ code (vals.getD t t)
      i := i + altCs[k]!.size
    | none =>
      res := res.push s[i]!
      i := i + 1
  return res

def linked (text : String) : Option String → String
  | some url => s!"[{text}]({url})"
  | none => text

/-! ## The delta: `render/view.py` -/

structure Finding where
  code : String
  severity : String
  data : Array (String × J)

structure Item where
  cls : String
  name : String
  data : Array (String × J) := #[]
  findings : Array Finding := #[]
  refs : Array String := #[]
  sub : Array String := #[]
  under : Option String := none
  module : Bool := false
  deriving Inhabited

instance : Inhabited Finding := ⟨⟨"", "", #[]⟩⟩

def Item.flagged (it : Item) : Array Finding :=
  it.findings.filter fun f => f.severity == "warn" || f.severity == "error"

def Item.datum? (it : Item) (k : String) : Option J := (it.data.find? (·.1 == k)).map (·.2)

def Item.routine (it : Item) : Bool :=
  (it.datum? "routine" |>.bind J.bool?).getD false && it.flagged.isEmpty

/-- `lead`, `(not flagged, routine)`, as a number that sorts the same. -/
def Item.lead (it : Item) : Nat :=
  (if it.flagged.isEmpty then 2 else 0) + (if it.routine then 1 else 0)

structure ClassView where
  key : String
  title : String
  component : Option String
  style : String
  count : String × String

structure Covered where
  what : String
  compared : Bool
  api : Bool

structure Loc where
  m : Option String
  l : Option Nat
  side : String

structure ModCtx where
  side : Option String
  changed : Option Bool

structure View where
  coverage : Array Covered
  shape : Array String
  added : String
  removed : String
  classes : Array ClassView
  items : Array Item
  listedBy : HashMap String (Array Item)
  locations : HashMap String Loc
  modules : HashMap String ModCtx
  renamed : HashMap String String

def View.listed (v : View) (cls : String) : Array Item := v.listedBy.getD cls #[]

def View.moduleOf (v : View) (name : String) : String :=
  ((v.locations.get? name).bind (·.m)).getD ""

def View.compared (v : View) (what : String) : Bool :=
  v.coverage.any fun c => c.what == what && c.compared

def View.flaggedItems (v : View) : Array Item := v.items.filter fun it => !it.flagged.isEmpty

private def need (j : J) (k : String) : Except String J :=
  match j.get? k with
  | some v => pure v
  | none => throw s!"it lacks or misshapes '{k}'"

private def item (d : J) : Except String Item := do
  let cls ← match (← need d "cls").str? with | some s => pure s | none => throw "cls"
  let name ← match (← need d "name").str? with | some s => pure s | none => throw "name"
  let findings := (d.get? "findings" |>.map J.arr! |>.getD #[]).map fun f =>
    { code := (f.get? "code" |>.bind J.str?).getD ""
      severity := (f.get? "severity" |>.bind J.str?).getD ""
      data := f.obj!.filter fun (k, _) => k != "code" && k != "severity" : Finding }
  let children := d.get? "children"
  return {
    cls, name, findings
    data := (d.get? "data" |>.map J.obj!).getD #[]
    refs := ((d.get? "refs" |>.map J.arr!).getD #[]).filterMap J.str?
    sub := ((children.bind (·.get? "sub") |>.map J.arr!).getD #[]).filterMap J.str?
    under := (d.get? "under").bind J.str?
    module := ((d.get? "module").bind J.bool?).getD false }

def View.ofJson (d : J) : Except String View := do
  match (d.get? "schema").bind J.nat? with
  | some n => if n < 1 || n > 1 then throw "its schema is not one this renderer reads (1 to 1)"
  | none => throw "its schema is not one this renderer reads (1 to 1)"
  let _ ← need d "fields"
  let coverage := ((d.get? "coverage").map J.arr! |>.getD #[]).map fun c =>
    { what := (c.get? "what" |>.bind J.str?).getD ""
      compared := (c.get? "compared" |>.bind J.bool?).getD false
      api := (c.get? "api" |>.bind J.bool?).getD true : Covered }
  let shape := (← need d "shape").arr!.filterMap J.str?
  let counts ← need d "counts"
  let classes := (← need d "classes").obj!.map fun (k, c) =>
    let cnt := (c.get? "count").map J.arr! |>.getD #[]
    { key := k
      title := (c.get? "title" |>.bind J.str?).getD ""
      component := (c.get? "component").bind J.str?
      style := (c.get? "style" |>.bind J.str?).getD "list"
      count := ((cnt[0]?.bind J.str?).getD "", (cnt[1]?.bind J.str?).getD "") : ClassView }
  let items ← (← need d "items").arr!.mapM item
  let mut listedBy : HashMap String (Array Item) := {}
  -- Build each class's array in place: take it out of the map before pushing.
  for it in items do
    if it.under.isNone then
      let a := listedBy.getD it.cls #[]
      listedBy := listedBy.erase it.cls
      listedBy := listedBy.insert it.cls (a.push it)
  let ctx := (d.get? "context").getD (.obj #[])
  let mut locations : HashMap String Loc := {}
  for (n, l) in ((ctx.get? "locations").map J.obj!).getD #[] do
    locations := locations.insert n
      { m := (l.get? "m").bind J.str?, l := (l.get? "l").bind J.nat?
        side := (l.get? "side" |>.bind J.str?).getD "" }
  let mut modules : HashMap String ModCtx := {}
  for (n, m) in ((ctx.get? "modules").map J.obj!).getD #[] do
    modules := modules.insert n
      { side := (m.get? "side").bind J.str?, changed := (m.get? "changed").bind J.bool? }
  let mut renamed : HashMap String String := {}
  for (n, r) in ((ctx.get? "renamed").map J.obj!).getD #[] do
    if let some r := r.str? then renamed := renamed.insert n r
  return { coverage, shape, classes, items, listedBy, locations, modules, renamed
           added := ((counts.get? "added").map J.pyStr).getD ""
           removed := ((counts.get? "removed").map J.pyStr).getD "" }

/-! ## Links: `render/links.py` -/

def GITHUB := "https://github.com"

def modulePath (mod : String) : String :=
  String.ofList (mod.toList.map fun c => if c == '.' then '/' else c) ++ ".lean"

private def hexUpper (n : Nat) : Char := if n < 10 then Char.ofNat (48 + n) else Char.ofNat (55 + n)

/-- `urllib.parse.quote`, keeping `/`. -/
def quote (s : String) : String := Id.run do
  let mut out := ""
  for b in s.toUTF8.toList do
    if (65 ≤ b && b ≤ 90) || (97 ≤ b && b ≤ 122) || (48 ≤ b && b ≤ 57) || b == 95 || b == 46 ||
        b == 45 || b == 126 || b == 47 then
      out := out.push (Char.ofNat b.toNat)
    else
      out := (out.push '%').push (hexUpper (b.toNat / 16)) |>.push (hexUpper (b.toNat % 16))
  return out

structure Links where
  repo : String
  diff : String
  head : Option String := none
  base : Option String := none

def Links.forPr (repo : String) (pr : Nat) (head base : Option String) : Links :=
  { repo, diff := s!"{GITHUB}/{repo}/pull/{pr}/files", head, base }

structure Sources where
  view : View
  links : Links
  perDecl : Bool := true

namespace Sources

def changed (s : Sources) (mod : String) : Option Bool := (s.view.modules.get? mod).bind (·.changed)

def url (s : Sources) (mod : String) (line : Option Nat) (headSide : Bool) : Option String :=
  let line := line.filter (· != 0)
  if s.changed mod == some false then
    let sha := (if headSide then s.links.head else s.links.base).filter (!·.isEmpty)
    sha.map fun sha => s!"{GITHUB}/{s.links.repo}/blob/{sha}/{quote (modulePath mod)}" ++
      (match line with | some l => s!"#L{l}" | none => "")
  else
    let path := modulePath (s.view.renamed.getD mod mod)
    let anchor := "diff-" ++ sha256Hex path ++
      (match line with | some l => (if headSide then "R" else "L") ++ toString l | none => "")
    some s!"{s.links.diff}#{anchor}"

def decl (s : Sources) (name : String) : Option String :=
  if !s.perDecl then none else
  match s.view.locations.get? name with
  | some loc =>
    match loc.m with
    | some m => if m.isEmpty then none else s.url m loc.l (loc.side == "head")
    | none => none
  | none => none

def module (s : Sources) (mod : String) : Option String :=
  s.url mod none ((s.view.modules.get? mod).bind (·.side) != some "base")

def unchanged (s : Sources) (name : String) : Bool :=
  match s.view.locations.get? name with
  | some { m := some m, .. } => !m.isEmpty && s.changed m == some false
  | _ => false

end Sources

/-! ## The phrasebook: `render/phrasebook.py` -/

def andList (xs : List String) : String :=
  match xs.reverse with
  | [x] => x
  | last :: rest => ", ".intercalate rest.reverse ++ " and " ++ last
  | [] => ""

def orList (xs : List String) : String :=
  match xs.reverse with
  | [x] => x
  | last :: rest => ", ".intercalate rest.reverse ++ " or " ++ last
  | [] => ""

def plural (k : Nat) (one : String) (many : Option String := none) : String :=
  s!"{k} " ++ (if k == 1 then one else many.getD (one ++ "s"))

def kindWord (k : Option String) : String :=
  match k with
  | some "ax" => "an axiom" | some "def" => "a definition" | some "thm" => "a theorem"
  | some "opaq" => "an opaque definition" | some "quot" => "a quotient primitive"
  | some "ind" => "an inductive type" | some "ctor" => "a constructor"
  | some "rec" => "a recursor" | some k => k | none => ""

def note (it : Item) : String :=
  let s (k : String) : String := ((it.datum? k).map J.pyStr).getD ""
  match it.cls with
  | "removed" | "added" | "mod-removed" | "mod-added" => ""
  | "mod-split" => s!"receives {s "moved_in"} moved declarations"
  | "moved" => s!"{s "from"} → {s "to"}"
  | "kind" => s!"was {kindWord ((it.datum? "from").bind J.str?)}, now {kindWord ((it.datum? "to").bind J.str?)}"
  | "aux" => if s "change" == "moved" then s!"realised in {s "to"} (was {s "from"})" else s "change"
  | _ => "; ".intercalate (it.data.toList.map fun (k, v) => k ++ " " ++ v.pyStr)

def finding (f : Finding) : String :=
  " ".intercalate (f.code :: f.data.toList.map fun (k, v) => k ++ " " ++ v.pyStr)

def flags (it : Item) : String := "; ".intercalate (it.flagged.toList.map finding)

def shapeLabel (shape : Array String) : String :=
  if shape.isEmpty then "no API change"
  else if shape.size == 1 then shape[0]!
  else s!"mixed ({" + ".intercalate shape.toList})"

def coverageNote (v : View) (api : Bool := true) : String :=
  let entries := v.coverage.filter fun c => c.api || !api
  let compared := (entries.filter (·.compared)).map (·.what)
  let missing := (entries.filter (!·.compared)).map (·.what)
  if missing.isEmpty then ""
  else if !compared.isEmpty && missing.size > compared.size then
    s!" (only {andList compared.toList} are compared)"
  else s!" ({andList missing.toList} are not compared)"

def headline (v : View) : String :=
  if v.shape.isEmpty then
    let words := [("statements", "statement"), ("attributes", "attribute"),
      ("docstrings", "docstring")].filterMap fun (c, w) => if v.compared c then some w else none
    let either := if v.compared "theorem proofs" then ", and no proof term either" else ""
    s!"No {orList ("declaration" :: words)} changed{either}{coverageNote v false}."
  else if v.shape.size == 1 && v.shape[0]! == "additions" then
    s!"{plural (v.listed "added").size "new declaration"}; nothing existing changed{coverageNote v}."
  else if v.shape.size == 1 && v.shape[0]! == "moves" then
    s!"{plural (v.listed "moved").size "declaration"} moved between modules, otherwise unchanged{coverageNote v}."
  else
    let counts := v.classes.toList.filterMap fun c =>
      let its := v.listed c.key
      if c.component.isSome && !its.isEmpty then
        some s!"{its.size} {if its.size != 1 then c.count.2 else c.count.1}"
      else none
    "; ".intercalate counts ++ "."

/-! ## Styles: `render/styles.py` -/

structure Layout where
  maxItems : Nat := 40
  maxDiffs : Nat := 10
  maxLinked : Nat := 30000

structure Page where
  view : View
  layout : Layout
  loc : Option Sources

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

namespace Page

def line (p : Page) (it : Item) (showFlags := false) (withNote := true) (link := true) : String :=
  Id.run do
  let loc := if link then p.loc else none
  let url := loc.bind fun s => if it.module then s.module it.name else s.decl it.name
  let mut s := "* " ++ linked (code it.name) url
  let n := if showFlags then flags it else if withNote then note it else ""
  if !n.isEmpty then s := s ++ " — " ++ withRefs n it.refs 320
  if !it.sub.isEmpty then s := s ++ underNote it.sub
  if let some l := loc then
    if !it.module && l.unchanged it.name then s := s ++ " _(in a file this PR does not change)_"
  return s

def moduleLink (p : Page) (mod : String) : String :=
  linked (code mod) (p.loc.bind (·.module mod))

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

def listSection (p : Page) (c : ClassView) (items : Array Item) : Array String :=
  #[s!"<details><summary>{c.title} ({items.size})</summary>", ""] ++
    p.listing (byLead items) p.layout.maxItems "" ++ #["", "</details>", ""]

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
  -- Python's `sorted(…, key=-len)`: stable, so ties keep their first appearance.
  let sorted := (groups.toList.mergeSort fun a b => a.2.size ≥ b.2.size).toArray
  let name (n : String) : String := match p.loc with
    | some s => linked (code n) (s.decl n)
    | none => code n
  let mut out := #[s!"<details><summary>{c.title} ({items.size})</summary>", ""]
  let cap := p.layout.maxItems
  for ((src, dst), names) in sorted do
    let n := names.size
    out := out.push s!"* {p.moduleLink src} → {p.moduleLink dst}: {n} declaration{if n != 1 then "s" else ""}"
    let shown := names.extract 0 cap
    out := out.push ("  " ++ ", ".intercalate (shown.toList.map name) ++
      (if names.size > shown.size then s!", _…and {names.size - shown.size} more_" else ""))
  return out ++ #["", "</details>", ""]

def noise (p : Page) (noise : Array (ClassView × Array Item)) : Array String := Id.run do
  let cap := p.layout.maxItems
  let total := noise.foldl (fun acc (_, its) => acc + its.size) 0
  let mut out := #[s!"<details><summary>Not counted as changes ({total})</summary>", ""]
  for (c, its) in noise do
    out := out ++ #[s!"**{c.title}** ({its.size})", ""]
    out := out ++ (its.extract 0 cap).map (p.line · (link := false))
    if its.size > cap then out := out.push s!"* _…and {its.size - cap} more_"
    out := out.push ""
  return out ++ #["</details>", ""]

end Page

/-! ## Markdown: `render/markdown.py` -/

def renderBody (v : View) (sha : Option String) (layout : Layout) (loc : Option Sources)
    (warnLoc : Option Sources := none) : String := Id.run do
  let page : Page := { view := v, layout, loc }
  let stamp := match sha with
    | some s => s!" (commit `{String.ofList (s.toList.take 7)}`)."
    | none => "."
  let mut out : Array String := #[
    "#### Declarations diff (Lean)", "",
    "> ✅ **Lean-aware diff** — post-build, computed from the Lean environment" ++ stamp, "",
    s!"**Shape: {shapeLabel v.shape}.** {esc (headline v) 600}", "",
    s!"* **+{v.added}** new declarations",
    s!"* **−{v.removed}** removed declarations", ""]
  let warns := v.flaggedItems
  if !warns.isEmpty then
    let n := warns.size
    let cap := layout.maxItems
    let box : Page := { page with loc := warnLoc <|> loc }
    out := out ++ #["> [!WARNING]",
      s!"> **{n} change{if n != 1 then "s" else ""} need{if n == 1 then "s" else ""} a reviewer's attention**",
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
    out := out ++ (if c.style == "by-module-pair" then page.moves c items else page.listSection c items)
  if !noise.isEmpty then out := out ++ page.noise noise
  return ("\n".intercalate out.toList).replace "-->" "--\\>"

def renderMarkdown (v : View) (sha : Option String) (links : Option Links) (layout : Layout) :
    String :=
  match links with
  | none => renderBody v sha layout none
  | some l =>
    let every : Sources := { view := v, links := l }
    let out := renderBody v sha layout (some every)
    if out.length > layout.maxLinked then
      renderBody v sha layout (some { every with perDecl := false }) (some every)
    else out

end RenderProbe

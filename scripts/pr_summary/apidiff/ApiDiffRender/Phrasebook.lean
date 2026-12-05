import ApiDiffRender.View

/-!
# The phrasebook

Every sentence the output says, written from a class's data and a finding's code and data, as
the Python's `render/phrasebook.py` has them. Analysis writes none.

* `note it` is what follows an item's name in its class's list. A class with no sentences of its
  own gets a plain default from its data, until it has them.
* `flags it` is what the warning box says of an item, from its findings.
* `headline v` is the one sentence under the shape.

The words are the plain text of the delta's strings: the Markdown format escapes them, and puts
names in code spans.
-/

namespace ApiDiff.Render

/-- `a`, `a and b`, `a, b and c`. -/
def andList (xs : List String) : String :=
  match xs.reverse with
  | [x] => x
  | last :: rest => ", ".intercalate rest.reverse ++ " and " ++ last
  | [] => ""

/-- `a`, `a or b`, `a, b or c`. -/
def orList (xs : List String) : String :=
  match xs.reverse with
  | [x] => x
  | last :: rest => ", ".intercalate rest.reverse ++ " or " ++ last
  | [] => ""

def plural (k : Nat) (one : String) (many : Option String := none) : String :=
  s!"{k} " ++ (if k == 1 then one else many.getD (one ++ "s"))

/-! ## Notes -/

def kindWord : Option J → String
  | some (.str "ax") => "an axiom" | some (.str "def") => "a definition"
  | some (.str "thm") => "a theorem" | some (.str "opaq") => "an opaque definition"
  | some (.str "quot") => "a quotient primitive" | some (.str "ind") => "an inductive type"
  | some (.str "ctor") => "a constructor" | some (.str "rec") => "a recursor"
  | none | some .null => "" | some j => j.pyStr

/-- For a class with no sentences yet: its data, as `key value` pairs. -/
def defaultNote (data : Array (String × J)) : String :=
  "; ".intercalate (data.toList.map fun (k, v) => k ++ " " ++ v.pyStr)

def note (it : Item) : String :=
  let s (k : String) : String := ((it.datum? k).map J.pyStr).getD ""
  match it.cls with
  | "removed" | "added" | "mod-removed" | "mod-added" => ""
  | "mod-split" => s!"receives {s "moved_in"} moved declarations"
  | "moved" => s!"{s "from"} → {s "to"}"
  | "kind" =>
    s!"was {kindWord (it.datum? "from")}, now {kindWord (it.datum? "to")}"
  | "aux" =>
    if (it.datum? "change").bind J.str? == some "moved" then s!"realised in {s "to"} (was {s "from"})"
    else s "change"
  | _ => defaultNote it.data

/-! ## Findings -/

/-- A finding's sentence; for a code with none yet, the code and its data. -/
def finding (f : Finding) : String :=
  " ".intercalate (f.code :: f.data.toList.map fun (k, v) => k ++ " " ++ v.pyStr)

/-- What the warning box says of an item. -/
def flags (it : Item) : String := "; ".intercalate (it.flagged.toList.map finding)

/-! ## The headline -/

/-- The shape, after `Shape:`: "additions", or "mixed (removals + additions)". With no change,
"no API change" where every part of the API was compared (`wholeApi`), and "no change found"
where not, since the headline then says what was compared. -/
def shapeLabel (shape : Array String) (wholeApi : Bool) : String :=
  if shape.isEmpty then (if wholeApi then "no API change" else "no change found")
  else if shape.size == 1 then shape[0]!
  else s!"mixed ({" + ".intercalate shape.toList})"

/-- What a headline saying that nothing else changed cannot vouch for: " (statements and
definition bodies are not compared)", or, where fewer things were compared than not, " (only
names, modules and kinds are compared)". `api` false: the headline says that no API changed, so
it also vouches for what is not API. -/
def coverageNote (v : View) (api : Bool := true) : String :=
  let entries := v.coverage.filter fun c => c.api || !api
  let compared := (entries.filter (·.compared)).map (·.what)
  let missing := (entries.filter (!·.compared)).map (·.what)
  if missing.isEmpty then ""
  else if !compared.isEmpty && missing.size > compared.size then
    s!" (only {andList compared.toList} are compared)"
  else s!" ({andList missing.toList} are not compared)"

/-- One sentence for the shape. Where it says that nothing else changed, it says what was not
compared, or what was. -/
def headline (v : View) : String :=
  if v.shape.isEmpty then
    let words := [("statements", "statement"), ("attributes", "attribute"),
      ("docstrings", "docstring")].filterMap fun (c, w) => if v.compared c then some w else none
    let either := if v.compared "theorem proofs" then ", and no proof term either" else ""
    s!"No {orList ("declaration" :: words)} changed{either}{coverageNote v false}."
  else if v.shape.size == 1 && v.shape[0]! == "additions" then
    s!"{plural (v.listed "added").size "new declaration"}; nothing existing changed{coverageNote v}."
  else if v.shape.size == 1 && v.shape[0]! == "moves" then
    s!"{plural (v.listed "moved").size "declaration"} moved between modules, otherwise unchanged\
      {coverageNote v}."
  else
    let counts := v.classes.toList.filterMap fun c =>
      let its := v.listed c.key
      if c.component.isSome && !its.isEmpty then
        some s!"{its.size} {if its.size != 1 then c.count.2 else c.count.1}"
      else none
    "; ".intercalate counts ++ "."

end ApiDiff.Render

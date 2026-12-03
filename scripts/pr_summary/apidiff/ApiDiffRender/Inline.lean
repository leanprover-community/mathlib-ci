import Std.Data.HashMap
import Std.Data.HashSet

/-!
# Markdown's inline pieces

`esc` for plain text, `code` for a name, and `withRefs` for a sentence that names declarations,
as the Python's `render/inline.py` has them. Every string the delta holds is untrusted: it comes
from the PR's build, or from the analysis that ran on it. So it goes through these, never
straight into the Markdown.

The Python's patterns use Unicode classes, and Lean's core has no Unicode tables:
* `pySpace` is `str.isspace`, which is what `\s` matches, exactly;
* `pyWord` approximates `\w`: ASCII letters, digits and `_`; the Latin, Greek and Cyrillic
  letters; the letter-like characters Lean allows in identifiers; and sub- and superscript
  digits and letters. It decides only whether a name mentioned in a note is found whole.
-/

namespace ApiDiff.Render
open Std

/-- `declsDiff.py`'s guard: every region marker ends in `-->`, so escaping the closer defeats any
attempt to forge one. Applied to the finished body. -/
def commentCloser : String := "-->"
def commentCloserEscape : String := "--\\>"

def pySpace (c : Char) : Bool :=
  let n := c.toNat
  c == ' ' || (9 ≤ n && n ≤ 13) || (0x1c ≤ n && n ≤ 0x1f) || n == 0x85 || n == 0xa0 ||
  n == 0x1680 || (0x2000 ≤ n && n ≤ 0x200a) || n == 0x2028 || n == 0x2029 || n == 0x202f ||
  n == 0x205f || n == 0x3000

private def wordBeyondAscii (n : Nat) : Bool :=
  -- Latin-1's letters, ordinals and numbers (`ª`, `²`, `µ`, `¼`), then Latin Extended and IPA.
  n == 0xaa || n == 0xb2 || n == 0xb3 || n == 0xb5 || n == 0xb9 || n == 0xba ||
  (0xbc ≤ n && n ≤ 0xbe) || (0xc0 ≤ n && n ≤ 0x2af && n != 0xd7 && n != 0xf7) ||
  -- Greek and Coptic, less its punctuation and signs.
  (0x370 ≤ n && n ≤ 0x3ff && n != 0x375 && n != 0x37e && n != 0x384 && n != 0x385 &&
    n != 0x387 && n != 0x3f6) ||
  -- Cyrillic, less its signs.
  (0x400 ≤ n && n ≤ 0x52f && !(0x482 ≤ n && n ≤ 0x489)) ||
  -- Superscript digits and letters.
  n == 0x2070 || n == 0x2071 || (0x2074 ≤ n && n ≤ 0x2079) || n == 0x207f

def pyWord (c : Char) : Bool :=
  c.isAlphanum || c == '_' ||
    (c.toNat ≥ 0x80 && (wordBeyondAscii c.toNat || Lean.isLetterLike c || Lean.isSubScriptAlnum c))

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

/-- Plain text from Lean source, made inert: one line, no HTML, bounded length. -/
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

/-- An inline code span that no backtick inside `name` can close early. -/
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

/-- Escape `text`, then show the names it mentions as code. A name matches only whole, so
`nnNorm_map` is not found inside `LinearIsometry.nnNorm_map`, and only its first occurrence, so
a declaration named `new` leaves the word in "(new name)" alone.

At each position the names are tried longest first, as the Python's regex tries its
alternatives. A name that escapes to nothing is left out: the Python's pattern would match it
empty, between characters. -/
def withRefs (text : String) (refs : Array String) (limit : Nat := 160) : String := Id.run do
  let out := esc text limit
  let mut keys : Array String := #[]
  let mut vals : HashMap String String := {}
  for r in refs do
    if r.isEmpty then continue
    let t := esc r 1000000
    if t.isEmpty then continue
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

end ApiDiff.Render

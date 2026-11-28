import Std.Data.HashMap

/-!
# JSON that keeps an object's keys in order

The delta is JSON, and its `classes` give the order of the comment's sections by the order of
their keys, as Python's `json.loads` keeps them. `Lean.Json` keeps an object's keys sorted, and
importing it would make the renderer's binary 137 MB rather than 7 MB, so the rendering library
reads JSON itself.

The delta is written in the PR's own CI job, so it is untrusted. The reader accepts exactly
RFC 8259's JSON, and where JSON leaves a choice it makes `json.loads`'s:
* a key given twice keeps its first place and its last value;
* numbers are kept as their text, since the delta holds only integers.

It rejects what `json.loads` accepts beyond the standard (`NaN`, `Infinity`), a lone surrogate,
which Python reads but cannot then write as UTF-8, and nesting deeper than `maxDepth`. No input
makes it panic.
-/

namespace ApiDiff

inductive J where
  | null
  | bool (b : Bool)
  | num (s : String)
  | str (s : String)
  | arr (a : Array J)
  | obj (kvs : Array (String × J))
  deriving Inhabited

namespace J

def get? (j : J) (k : String) : Option J :=
  match j with
  | .obj kvs => (kvs.find? (·.1 == k)).map (·.2)
  | _ => none

def str? : J → Option String
  | .str s => some s
  | _ => none

/-- A non-negative integer, written without a fraction or an exponent, as Python's `int`. -/
def nat? : J → Option Nat
  | .num s => s.toNat?
  | _ => none

def bool? : J → Option Bool
  | .bool b => some b
  | _ => none

def arr? : J → Option (Array J)
  | .arr a => some a
  | _ => none

def obj? : J → Option (Array (String × J))
  | .obj kvs => some kvs
  | _ => none

private def hexLower (n : Nat) : Char :=
  if n < 10 then Char.ofNat (48 + n) else Char.ofNat (87 + n)

/-- Python's `repr` of a string, for a string inside a list or an object. Python escapes every
character that `str.isprintable` rejects; this escapes the ASCII and Latin-1 ones and keeps the
rest, which Lean's core has no tables to tell apart. -/
def pyRepr (s : String) : String := Id.run do
  let q := if s.contains '\'' && !s.contains '"' then '"' else '\''
  let mut out := "".push q
  for c in s.toList do
    let n := c.toNat
    if c == '\\' then out := out ++ "\\\\"
    else if c == q then out := (out.push '\\').push c
    else if c == '\n' then out := out ++ "\\n"
    else if c == '\r' then out := out ++ "\\r"
    else if c == '\t' then out := out ++ "\\t"
    else if n < 0x20 || (0x7f ≤ n && n ≤ 0xa0) || n == 0xad then
      out := ((out ++ "\\x").push (hexLower (n / 16))).push (hexLower (n % 16))
    else out := out.push c
  return out.push q

mutual

/-- Python's `repr` of a JSON value. -/
partial def pyReprValue : J → String
  | .str s => pyRepr s
  | j => pyStr j

/-- Python's `str` of a JSON value, as an f-string prints it: a string as itself, and a list or
an object as Python writes one. -/
partial def pyStr : J → String
  | .null => "None"
  | .bool b => if b then "True" else "False"
  | .num s => s
  | .str s => s
  | .arr a => "[" ++ ", ".intercalate (a.toList.map pyReprValue) ++ "]"
  | .obj kvs =>
    "{" ++ ", ".intercalate (kvs.toList.map fun (k, v) => pyRepr k ++ ": " ++ pyReprValue v) ++ "}"

end

end J

/-! ## Reading -/

section Parse

/-- How deep arrays and objects may nest. The delta nests five deep. -/
def maxDepth : Nat := 512

/-- The byte at `i`, or 0 past the end: 0 is never valid where a byte is read, so reading past
the end fails as a byte out of place would. -/
@[inline] private def byteAt (a : ByteArray) (i : Nat) : UInt8 :=
  if h : i < a.size then a[i] else 0

@[inline] private def skipWs (a : ByteArray) (i : Nat) : Nat := Id.run do
  let mut i := i
  while i < a.size do
    let c := byteAt a i
    if c == 32 || c == 10 || c == 13 || c == 9 then i := i + 1 else break
  return i

@[inline] private def isDigit (c : UInt8) : Bool := 48 ≤ c && c ≤ 57

private def hexDigit (c : UInt8) : Except String Nat :=
  if isDigit c then pure (c - 48).toNat
  else if 97 ≤ c && c ≤ 102 then pure (c - 87).toNat
  else if 65 ≤ c && c ≤ 70 then pure (c - 55).toNat
  else throw "a \\u escape with a character that is not hexadecimal"

private def hex4 (a : ByteArray) (i : Nat) : Except String Nat := do
  let mut n := 0
  for k in [0:4] do
    n := n * 16 + (← hexDigit (byteAt a (i + k)))
  return n

private def pushUtf8 (b : ByteArray) (cp : Nat) : ByteArray :=
  if cp < 0x80 then b.push cp.toUInt8
  else if cp < 0x800 then
    (b.push (0xC0 ||| (cp >>> 6)).toUInt8).push (0x80 ||| (cp &&& 0x3F)).toUInt8
  else if cp < 0x10000 then
    ((b.push (0xE0 ||| (cp >>> 12)).toUInt8).push (0x80 ||| ((cp >>> 6) &&& 0x3F)).toUInt8).push
      (0x80 ||| (cp &&& 0x3F)).toUInt8
  else
    (((b.push (0xF0 ||| (cp >>> 18)).toUInt8).push (0x80 ||| ((cp >>> 12) &&& 0x3F)).toUInt8).push
      (0x80 ||| ((cp >>> 6) &&& 0x3F)).toUInt8).push (0x80 ||| (cp &&& 0x3F)).toUInt8

private def decode (b : ByteArray) : Except String String :=
  match String.fromUTF8? b with
  | some s => pure s
  | none => throw "a string is not UTF-8"

/-- The string whose opening quote is at `i`, and the index after its closing quote. -/
private def str (a : ByteArray) (i : Nat) : Except String (String × Nat) := do
  let start := i + 1
  let mut j := start
  -- The common case: no escape. A control character ends the scan too, to be rejected below.
  while j < a.size && byteAt a j != 34 && byteAt a j != 92 && byteAt a j ≥ 32 do
    j := j + 1
  if byteAt a j == 34 then
    return (← decode (a.extract start j), j + 1)
  let mut out := a.extract start j
  let mut k := j
  repeat
    if k ≥ a.size then throw "a string is not closed"
    let c := byteAt a k
    if c == 34 then
      return (← decode out, k + 1)
    if c < 32 then
      throw s!"a control character in a string at {k}"
    if c == 92 then
      let e := byteAt a (k + 1)
      if e == 117 then  -- `\u`
        let cp ← hex4 a (k + 2)
        if 0xD800 ≤ cp && cp < 0xDC00 then
          let lo ← if byteAt a (k + 6) == 92 && byteAt a (k + 7) == 117 then hex4 a (k + 8)
            else pure 0
          if !(0xDC00 ≤ lo && lo < 0xE000) then throw s!"a lone surrogate at {k}"
          out := pushUtf8 out (0x10000 + ((cp - 0xD800) <<< 10) + (lo - 0xDC00))
          k := k + 12
        else if 0xDC00 ≤ cp && cp < 0xE000 then
          throw s!"a lone surrogate at {k}"
        else
          out := pushUtf8 out cp
          k := k + 6
      else
        let r : UInt8 ← match e with
          | 110 => pure 10 | 116 => pure 9 | 114 => pure 13 | 98 => pure 8 | 102 => pure 12
          | 34 => pure 34 | 92 => pure 92 | 47 => pure 47
          | _ => throw s!"an escape JSON does not have at {k}"
        out := out.push r
        k := k + 2
    else
      out := out.push c
      k := k + 1
  throw "unreachable"

/-- The number at `i`, by JSON's grammar, and the index after it. -/
private def number (a : ByteArray) (i : Nat) : Except String (J × Nat) := do
  let digits (k : Nat) : Except String Nat := do
    if !isDigit (byteAt a k) then throw s!"a digit expected at {k}"
    let mut k := k
    while isDigit (byteAt a k) do k := k + 1
    return k
  let mut k := i
  if byteAt a k == 45 then k := k + 1  -- `-`
  if byteAt a k == 48 then k := k + 1  -- a leading `0` stands alone
  else k ← digits k
  if byteAt a k == 46 then k ← digits (k + 1)  -- `.`
  if byteAt a k == 101 || byteAt a k == 69 then  -- `e`, `E`
    k := k + 1
    if byteAt a k == 43 || byteAt a k == 45 then k := k + 1
    k ← digits k
  return (.num (← decode (a.extract i k)), k)

private def lit (a : ByteArray) (i : Nat) (s : String) (v : J) : Except String (J × Nat) :=
  let b := s.toUTF8
  if a.extract i (i + b.size) == b then pure (v, i + b.size)
  else throw s!"an unexpected word at {i}"

/-- An object's keys and values, with a key given again taking the place of the first: an index
by key once there are more than `small` of them, a scan before that. -/
private structure Fields where
  kvs : Array (String × J) := #[]
  index : Std.HashMap String Nat := {}

private def Fields.small : Nat := 8

private def Fields.set (f : Fields) (k : String) (v : J) : Fields :=
  let at? := if f.kvs.size ≤ Fields.small then f.kvs.findIdx? (·.1 == k) else f.index.get? k
  match at? with
  | some p => { f with kvs := f.kvs.set! p (k, v) }
  | none =>
    let kvs := f.kvs.push (k, v)
    if kvs.size ≤ Fields.small then { f with kvs }
    else if kvs.size == Fields.small + 1 then
      { kvs, index := (List.range kvs.size).foldl (fun m p => m.insert kvs[p]!.1 p) {} }
    else { kvs, index := f.index.insert k (kvs.size - 1) }

partial def value (a : ByteArray) (i : Nat) (depth : Nat := 0) : Except String (J × Nat) := do
  let i := skipWs a i
  if i ≥ a.size then throw "the input ends where a value was expected"
  let c := byteAt a i
  if c == 123 || c == 91 then
    if depth ≥ maxDepth then throw s!"nesting deeper than {maxDepth} at {i}"
  if c == 123 then  -- {
    let mut f : Fields := {}
    let mut k := skipWs a (i + 1)
    if byteAt a k == 125 then return (.obj #[], k + 1)
    repeat
      k := skipWs a k
      if byteAt a k != 34 then throw s!"a key expected at {k}"
      let (key, k1) ← str a k
      k := skipWs a k1
      if byteAt a k != 58 then throw s!"':' expected at {k}"
      let (v, k2) ← value a (k + 1) (depth + 1)
      f := f.set key v
      k := skipWs a k2
      let d := byteAt a k
      if d == 44 then k := k + 1
      else if d == 125 then return (.obj f.kvs, k + 1)
      else throw s!"',' or '}' expected at {k}"
    throw "unreachable"
  else if c == 91 then  -- [
    let mut xs : Array J := #[]
    let mut k := skipWs a (i + 1)
    if byteAt a k == 93 then return (.arr xs, k + 1)
    repeat
      let (v, k1) ← value a k (depth + 1)
      xs := xs.push v
      k := skipWs a k1
      let d := byteAt a k
      if d == 44 then k := k + 1
      else if d == 93 then return (.arr xs, k + 1)
      else throw s!"',' or ']' expected at {k}"
    throw "unreachable"
  else if c == 34 then
    let (s, k) ← str a i
    return (.str s, k)
  else if c == 116 then lit a i "true" (.bool true)
  else if c == 102 then lit a i "false" (.bool false)
  else if c == 110 then lit a i "null" .null
  else if c == 45 || isDigit c then number a i
  else throw s!"an unexpected byte at {i}"

/-- The JSON document `a`. -/
def J.parse (a : ByteArray) : Except String J := do
  let (v, k) ← value a 0
  let k := skipWs a k
  if k != a.size then throw s!"more after the value, at {k}"
  return v

end Parse

/-! ## Writing

The analysis writes the delta as Python's `json.dumps(…, indent=1, ensure_ascii=False)` does, so
that the two engines' deltas can be compared as bytes. -/

section Write

private def hexWord (n : Nat) : String :=
  let d (k : Nat) : Char := let v := (n >>> (4 * k)) % 16
    if v < 10 then Char.ofNat (48 + v) else Char.ofNat (87 + v)
  String.ofList [d 3, d 2, d 1, d 0]

/-- `s` as a JSON string: Python's escapes with `ensure_ascii=False`, which leave every character
from U+0020 on as it is, but for `"` and `\`. -/
def J.quote (out : String) (s : String) : String := Id.run do
  let mut out := out.push '"'
  for c in s.toList do
    out := match c with
      | '"' => out ++ "\\\""
      | '\\' => out ++ "\\\\"
      | '\n' => out ++ "\\n"
      | '\r' => out ++ "\\r"
      | '\t' => out ++ "\\t"
      | '\x08' => out ++ "\\b"
      | '\x0c' => out ++ "\\f"
      | c => if c.toNat < 0x20 then out ++ "\\u" ++ hexWord c.toNat else out.push c
  return out.push '"'

/-- Appends `j`, indented by one space a level, nested `depth` deep. -/
partial def J.write (out : String) (j : J) (depth : Nat := 0) : String :=
  let pad (d : Nat) := "".pushn ' ' d
  match j with
  | .null => out ++ "null"
  | .bool b => out ++ (if b then "true" else "false")
  | .num s => out ++ s
  | .str s => J.quote out s
  | .arr xs => Id.run do
    if xs.isEmpty then return out ++ "[]"
    let mut out := out.push '['
    let mut first := true
    for x in xs do
      out := (if first then out else out.push ',') ++ "\n" ++ pad (depth + 1)
      first := false
      out := J.write out x (depth + 1)
    return out ++ "\n" ++ pad depth ++ "]"
  | .obj kvs => Id.run do
    if kvs.isEmpty then return out ++ "{}"
    let mut out := out.push '{'
    let mut first := true
    for (k, v) in kvs do
      out := (if first then out else out.push ',') ++ "\n" ++ pad (depth + 1)
      first := false
      out := J.write (J.quote out k ++ ": ") v (depth + 1)
    return out ++ "\n" ++ pad depth ++ "}"

/-- Appends `j` on one line, as Python's `json.dumps(…, ensure_ascii=False)` writes it by
default. -/
partial def J.writeLine (out : String) (j : J) : String :=
  match j with
  | .arr xs => Id.run do
    let mut out := out.push '['
    for h : i in [0:xs.size] do
      out := J.writeLine (if i == 0 then out else out ++ ", ") xs[i]
    return out.push ']'
  | .obj kvs => Id.run do
    let mut out := out.push '{'
    for h : i in [0:kvs.size] do
      let (k, v) := kvs[i]
      out := J.writeLine (J.quote (if i == 0 then out else out ++ ", ") k ++ ": ") v
    return out.push '}'
  | j => J.write out j

/-- `j` as a document, with a newline after it. -/
def J.render (j : J) : String := (J.write "" j).push '\n'

end Write

end ApiDiff

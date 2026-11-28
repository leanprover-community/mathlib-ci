/-!
A JSON reader that keeps the order of an object's keys, as Python's `json.loads` does. The
delta's `classes` are listed in the order their sections are rendered, and `Lean.Json` keeps an
object's keys sorted, so it cannot be used on the delta as it is written today.

Numbers are kept as their text: the delta has only integers.
-/

namespace RenderProbe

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

def nat? : J → Option Nat
  | .num s => s.toNat?
  | _ => none

def bool? : J → Option Bool
  | .bool b => some b
  | _ => none

def arr! : J → Array J
  | .arr a => a
  | _ => #[]

def obj! : J → Array (String × J)
  | .obj kvs => kvs
  | _ => #[]

/-- Python's `str()` of a JSON value, as an f-string prints it. Lists and objects are not
needed by the delta's notes yet, and print roughly. -/
partial def pyStr : J → String
  | .null => "None"
  | .bool b => if b then "True" else "False"
  | .num s => s
  | .str s => s
  | .arr a => "[" ++ ", ".intercalate (a.toList.map pyStr) ++ "]"
  | .obj kvs => "{" ++ ", ".intercalate (kvs.toList.map fun (k, v) => k ++ ": " ++ pyStr v) ++ "}"

end J

section Parse

@[inline] private def skipWs (a : ByteArray) (i : Nat) : Nat := Id.run do
  let mut i := i
  while i < a.size do
    let c := a[i]!
    if c == 32 || c == 10 || c == 13 || c == 9 then i := i + 1 else break
  return i

private def hexDigit (c : UInt8) : Except String Nat :=
  if 48 ≤ c && c ≤ 57 then pure (c - 48).toNat
  else if 97 ≤ c && c ≤ 102 then pure (c - 87).toNat
  else if 65 ≤ c && c ≤ 70 then pure (c - 55).toNat
  else throw "bad \\u escape"

private def hex4 (a : ByteArray) (i : Nat) : Except String Nat := do
  if i + 4 > a.size then throw "short \\u escape"
  let mut n := 0
  for k in [0:4] do
    n := n * 16 + (← hexDigit a[i + k]!)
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
  while j < a.size && a[j]! != 34 && a[j]! != 92 do
    j := j + 1
  if j < a.size && a[j]! == 34 then
    return (← decode (a.extract start j), j + 1)
  let mut out := a.extract start j
  let mut k := j
  repeat
    if k ≥ a.size then throw "unterminated string"
    let c := a[k]!
    if c == 34 then
      return (← decode out, k + 1)
    if c == 92 then
      let e := a[k + 1]!
      if e == 117 then
        let cp ← hex4 a (k + 2)
        if 0xD800 ≤ cp && cp < 0xDC00 && a[k + 6]! == 92 && a[k + 7]! == 117 then
          let lo ← hex4 a (k + 8)
          out := pushUtf8 out (0x10000 + ((cp - 0xD800) <<< 10) + (lo - 0xDC00))
          k := k + 12
        else
          out := pushUtf8 out cp
          k := k + 6
      else
        let r : UInt8 := match e with
          | 110 => 10 | 116 => 9 | 114 => 13 | 98 => 8 | 102 => 12
          | _ => e  -- `"`, `\`, `/`
        out := out.push r
        k := k + 2
    else
      out := out.push c
      k := k + 1
  throw "unreachable"

private def isNumByte (c : UInt8) : Bool :=
  (48 ≤ c && c ≤ 57) || c == 45 || c == 43 || c == 46 || c == 101 || c == 69

private def lit (a : ByteArray) (i : Nat) (s : String) (v : J) : Except String (J × Nat) :=
  let b := s.toUTF8
  if a.extract i (i + b.size) == b then pure (v, i + b.size)
  else throw s!"bad literal at {i}"

partial def value (a : ByteArray) (i : Nat) : Except String (J × Nat) := do
  let i := skipWs a i
  if i ≥ a.size then throw "unexpected end"
  let c := a[i]!
  if c == 123 then  -- {
    let mut kvs : Array (String × J) := #[]
    let mut k := skipWs a (i + 1)
    if a[k]! == 125 then return (.obj kvs, k + 1)
    repeat
      k := skipWs a k
      if a[k]! != 34 then throw s!"a key expected at {k}"
      let (key, k1) ← str a k
      k := skipWs a k1
      if a[k]! != 58 then throw s!"':' expected at {k}"
      let (v, k2) ← value a (k + 1)
      kvs := kvs.push (key, v)
      k := skipWs a k2
      let d := a[k]!
      if d == 44 then k := k + 1
      else if d == 125 then return (.obj kvs, k + 1)
      else throw s!"',' or '}' expected at {k}"
    throw "unreachable"
  else if c == 91 then  -- [
    let mut xs : Array J := #[]
    let mut k := skipWs a (i + 1)
    if a[k]! == 93 then return (.arr xs, k + 1)
    repeat
      let (v, k1) ← value a k
      xs := xs.push v
      k := skipWs a k1
      let d := a[k]!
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
  else if isNumByte c then
    let mut k := i
    while k < a.size && isNumByte a[k]! do k := k + 1
    return (.num (← decode (a.extract i k)), k)
  else throw s!"unexpected byte {c} at {i}"

def parse (a : ByteArray) : Except String J := do
  let (v, k) ← value a 0
  if skipWs a k != a.size then throw s!"trailing data at {k}"
  return v

end Parse

end RenderProbe

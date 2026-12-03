import ApiDiffRender.Sha256
import ApiDiffRender.View

/-!
# Links

Where each name and module in the output links to, from the delta's context alone, as the
Python's `render/links.py` has it. A module's name reaches a URL only through a hash or `quote`,
and a line only as a number.
-/

namespace ApiDiff.Render

def github : String := "https://github.com"

/-- `Mathlib.Order.Basic` → `Mathlib/Order/Basic.lean`. -/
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

/-- Where links to the source go.

`diff` is a page showing the comparison's diff. GitHub anchors each file in it by the SHA-256 of
its path (`#diff-…`), and each line by its side and number (`R12` in the head, `L12` in the
base). A line outside the changed regions lands on its file. A file the diff does not show is
linked at a commit instead: `head` for the head side, `base` for the base. -/
structure Links where
  repo : String
  diff : String
  head : Option String := none
  base : Option String := none

/-- The PR's Files changed tab. It shows the PR's newest commit: the one compared, except
between a push and the comparison of it, which rewrites the comment. -/
def Links.forPr (repo : String) (pr : Nat) (head base : Option String) : Links :=
  { repo, diff := s!"{github}/{repo}/pull/{pr}/files", head, base }

/-- A commit's own page, whose diff is the comparison's when the base is its parent. -/
def Links.forCommit (repo sha : String) : Links :=
  { repo, diff := s!"{github}/{repo}/commit/{sha}", head := some sha }

/-- Links to the declarations and modules of one delta. With `perDecl` false, only the modules
are linked, which keeps a long section within `max-linked-section`. -/
structure Sources where
  view : View
  links : Links
  perDecl : Bool := true

namespace Sources

/-- Is the module's file in the diff? None when that is not known. -/
def changed (s : Sources) (mod : String) : Option Bool :=
  (s.view.modules.get? mod).bind (·.changed)

def url (s : Sources) (mod : String) (line : Option Nat) (headSide : Bool) : Option String :=
  let line := line.filter (· != 0)
  if s.changed mod == some false then
    let sha := (if headSide then s.links.head else s.links.base).filter (!·.isEmpty)
    sha.map fun sha => s!"{github}/{s.links.repo}/blob/{sha}/{quote (modulePath mod)}" ++
      (match line with | some l => s!"#L{l}" | none => "")
  else
    let path := modulePath (s.view.renamed.getD mod mod)
    let anchor := "diff-" ++ sha256Hex path ++
      (match line with | some l => (if headSide then "R" else "L") ++ toString l | none => "")
    some s!"{s.links.diff}#{anchor}"

/-- A declaration's line: where it is now, or where it was if it is gone. -/
def decl (s : Sources) (name : String) : Option String :=
  if !s.perDecl then none else
  match s.view.locations.get? name with
  | some { m := some m, l, side } => if m.isEmpty then none else s.url m l (side == "head")
  | _ => none

def module (s : Sources) (mod : String) : Option String :=
  s.url mod none ((s.view.modules.get? mod).bind (·.side) != some "base")

/-- Is the declaration in a file this PR does not change? Then what changed it was made
elsewhere: an `attribute` command in another file, or, for a proof, a change upstream. -/
def unchanged (s : Sources) (name : String) : Bool :=
  match s.view.locations.get? name with
  | some { m := some m, .. } => !m.isEmpty && s.changed m == some false
  | _ => false

end Sources

end ApiDiff.Render

#### Declarations diff (Lean)

> ✅ **Lean-aware diff** — post-build, computed from the Lean environment (commit `0123456`).

**Shape: mixed (removals + additions + moves + kind changes + odd changes).** 45 removals or renames; 2 modules deleted; 8 new declarations; 2 new modules; 1 module split off; 46 moves; 2 changes of kind; 1 odd change.

* **+8** new declarations
* **−46** removed declarations

> [!WARNING]
> **3 changes need a reviewer's attention**
>
> * [`Edge.removed_05`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976L15) — no-deprecation since 2026-11-01
> * [`Edge.removed_00.sub`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1L3) — gone-with-parent of Edge.removed_00
> * [`Mathlib.Ω.β₁`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c272d8633a27ddd4e9b95bc9a30557dacb7369e06738f006ee7fc20f63f4f95) — odd-module n 2

<details><summary>Removed or renamed (45)</summary>

* [`Mathlib.B.C`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976) (11)
  * [`Edge.removed_05`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976L15)
  * [`Edge.removed_01`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976L11)
  * [`Edge.removed_09`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976L19)
  * [`Edge.removed_13`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976L23)
  * [`Edge.removed_17`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976L27)
  * [`Edge.removed_21`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976)
  * [`Edge.removed_25`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976L35)
  * [`Edge.removed_29`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976L39)
  * [`Edge.removed_33`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976L43)
  * [`Edge.removed_37`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976L47)
  * [`Edge.removed_41`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976L51)
* [`Mathlib.A`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1) (12)
  * [`Edge.removed_00`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1) _(and 1 declaration under it)_
  * [`Edge.removed_04`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1L14)
  * [`Edge.removed_08`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1L18)
  * [`Edge.removed_12`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1L22)
  * [`Edge.removed_16`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1L26)
  * [`Edge.removed_20`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1L30)
  * [`Edge.removed_24`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1L34)
  * [`Edge.removed_28`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1)
  * [`Edge.removed_32`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1L42)
  * [`Edge.removed_36`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1L46)
  * [`Edge.removed_40`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1L50)
  * [`Edge.removed_44`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1L54)
* [`Mathlib.Old`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9) (11)
  * [`Edge.removed_02`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9L12)
  * [`Edge.removed_10`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9L20)
  * [`Edge.removed_14`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9)
  * [`Edge.removed_18`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9L28)
  * [`Edge.removed_22`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9L32)
  * [`Edge.removed_26`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9L36)
  * [`Edge.removed_30`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9L40)
  * [`Edge.removed_34`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9L44)
  * [`Edge.removed_38`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9L48)
  * [`Edge.removed_42`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9)
  * [`Edge.removed_06`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9L16)
* [`Mathlib.Unknown`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-c52b9d23f0a74d7599a74ea70a168f70da9e0ac20c5446b615763ea39a44dee4) (11)
  * [`Edge.removed_03`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-c52b9d23f0a74d7599a74ea70a168f70da9e0ac20c5446b615763ea39a44dee4L13)
  * [`Edge.removed_07`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-c52b9d23f0a74d7599a74ea70a168f70da9e0ac20c5446b615763ea39a44dee4)
  * [`Edge.removed_11`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-c52b9d23f0a74d7599a74ea70a168f70da9e0ac20c5446b615763ea39a44dee4L21)
  * [`Edge.removed_15`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-c52b9d23f0a74d7599a74ea70a168f70da9e0ac20c5446b615763ea39a44dee4L25)
  * [`Edge.removed_19`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-c52b9d23f0a74d7599a74ea70a168f70da9e0ac20c5446b615763ea39a44dee4L29)
  * [`Edge.removed_23`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-c52b9d23f0a74d7599a74ea70a168f70da9e0ac20c5446b615763ea39a44dee4L33)
  * _…and 5 more_

</details>

<details><summary>Modules deleted (2)</summary>

* [`Mathlib.Gone`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-7177e06930adcd6544b22c2b2a990e3be2c2c03ab7c8a0e97be8e0283cad0146)
* [`Mathlib.Old`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9)

</details>

<details><summary>New declarations (8)</summary>

* [`Mathlib.A`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1) (3)
  * [`Foo.bar'`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1R1)
  * [`a+b`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1R2)
  * [`Edge.made_parent`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1R30)
* [`Mathlib.B.C`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976) (1)
  * [`x<y&z`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976R20)
* [`Mathlib.D`](https://github.com/leanprover-community/mathlib4/blob/0123456789abcdef0123456789abcdef01234567/Mathlib/D.lean) (1)
  * [`ℝ.sqrt_two`](https://github.com/leanprover-community/mathlib4/blob/0123456789abcdef0123456789abcdef01234567/Mathlib/D.lean#L7) _(in a file this PR does not change)_
* [`Mathlib.New`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9) (2)
  * [`weird name with spaces`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R9)
  * [``` ``tick`ed`` ```](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R12)
* [`Mathlib.Ω.β₁`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c272d8633a27ddd4e9b95bc9a30557dacb7369e06738f006ee7fc20f63f4f95) (1)
  * [`α_β₁`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c272d8633a27ddd4e9b95bc9a30557dacb7369e06738f006ee7fc20f63f4f95R4)

</details>

<details><summary>New modules (2)</summary>

* [`Mathlib.Ω.β₁`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c272d8633a27ddd4e9b95bc9a30557dacb7369e06738f006ee7fc20f63f4f95)
* [`Mathlib.New`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9)

</details>

<details><summary>Modules split off (1)</summary>

* [`Mathlib.New`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9) — receives 42 moved declarations

</details>

<details><summary>Moved to another module (46)</summary>

* [`Mathlib.Old`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9) → [`Mathlib.New`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9): 42 declarations
  [`Edge.moved_00`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R100), [`Edge.moved_01`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R101), [`Edge.moved_02`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R102), [`Edge.moved_03`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R103), [`Edge.moved_04`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R104), [`Edge.moved_05`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R105), [`Edge.moved_06`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R106), [`Edge.moved_07`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R107), [`Edge.moved_08`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R108), [`Edge.moved_09`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R109), [`Edge.moved_10`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R110), [`Edge.moved_11`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R111), [`Edge.moved_12`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R112), [`Edge.moved_13`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R113), [`Edge.moved_14`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R114), [`Edge.moved_15`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R115), [`Edge.moved_16`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R116), [`Edge.moved_17`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R117), [`Edge.moved_18`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R118), [`Edge.moved_19`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R119), [`Edge.moved_20`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R120), [`Edge.moved_21`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R121), [`Edge.moved_22`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R122), [`Edge.moved_23`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R123), [`Edge.moved_24`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R124), [`Edge.moved_25`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R125), [`Edge.moved_26`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R126), [`Edge.moved_27`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R127), [`Edge.moved_28`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R128), [`Edge.moved_29`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R129), [`Edge.moved_30`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R130), [`Edge.moved_31`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R131), [`Edge.moved_32`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R132), [`Edge.moved_33`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R133), [`Edge.moved_34`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R134), [`Edge.moved_35`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R135), [`Edge.moved_36`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R136), [`Edge.moved_37`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R137), [`Edge.moved_38`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R138), [`Edge.moved_39`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-8c0ebeba07b6172b2da37001cc421221af3a1019def058e19b98e64fd67d7fd9R139), _…and 2 more_
* [`Mathlib.A`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1) → [`Mathlib.D`](https://github.com/leanprover-community/mathlib4/blob/0123456789abcdef0123456789abcdef01234567/Mathlib/D.lean): 2 declarations
  [`Edge.A_to_D_0`](https://github.com/leanprover-community/mathlib4/blob/0123456789abcdef0123456789abcdef01234567/Mathlib/D.lean#L50), [`Edge.A_to_D_1`](https://github.com/leanprover-community/mathlib4/blob/0123456789abcdef0123456789abcdef01234567/Mathlib/D.lean#L51)
* [`Mathlib.B.C`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-f0017231b018ecc1cb8cabac584fbb057917a5a0103b6e8338e54274afb13976) → [`Mathlib.A`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1): 2 declarations
  [`Edge.C_to_A_0`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1R50), [`Edge.C_to_A_1`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1R51)

</details>

<details><summary>Kind changed (2)</summary>

* [`Mathlib.A`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1) (1)
  * [`Edge.kind2`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1R16) — was an axiom, now mystery
* [`Mathlib.D`](https://github.com/leanprover-community/mathlib4/blob/0123456789abcdef0123456789abcdef01234567/Mathlib/D.lean) (1)
  * [`Edge.kind`](https://github.com/leanprover-community/mathlib4/blob/0123456789abcdef0123456789abcdef01234567/Mathlib/D.lean#L15) — was a definition, now a theorem _(in a file this PR does not change)_

</details>

<details><summary>Odd (1)</summary>

* [`Edge.odd`](https://github.com/leanprover-community/mathlib4/commit/0123456789abcdef0123456789abcdef01234567#diff-83a2912661ed6154d176a3af3def0ad342b216ef78ebf50ca2df88fd3eed5bc1R40) — n 3; xs ['a', "b'c", 'd"e']; o {'k': None, 't': True}; msg long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long …

</details>

<details><summary>Not counted as changes (19)</summary>

**Names Lean made** (16)

* `Edge.aux1` — replaced by `a+b` and `Foo.bar'` and a+b again
* `Edge.aux2` — see `Foo.bar'`.x, not Foo.bar' &lt;b&gt;bold&lt;/b&gt; &amp; --&gt; done
* `Edge.aux3` — αβ₁ is not `α_β₁`, which is ``` ``tick`ed`` ```
* `Edge.aux4` — realised in Mathlib.New (was Mathlib.Old)
* `Edge.aux_more_00` — new
* `Edge.aux_more_01` — new
* `Edge.aux_more_02` — new
* `Edge.aux_more_03` — new
* `Edge.aux_more_04` — new
* `Edge.aux_more_05` — new
* `Edge.aux_more_06` — new
* `Edge.aux_more_07` — new
* `Edge.aux_more_08` — new
* `Edge.aux_more_09` — new
* `Edge.aux_more_10` — new
* `Edge.aux_more_11` — new

**Quiet** (3)

* `Edge.quiet_0` — why reason 0
* `Edge.quiet_1` — why reason 1
* `Edge.quiet_2` — why reason 2

</details>

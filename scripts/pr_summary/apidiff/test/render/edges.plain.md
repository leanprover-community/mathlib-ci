#### Declarations diff (Lean)

> ✅ **Lean-aware diff** — post-build, computed from the Lean environment (commit `0123456`).

**Shape: mixed (removals + additions + moves + kind changes + odd changes).** 45 removals or renames; 2 modules deleted; 8 new declarations; 2 new modules; 1 module split off; 46 moves; 2 changes of kind; 1 odd change.

* **+8** new declarations
* **−46** removed declarations

> [!WARNING]
> **3 changes need a reviewer's attention**
>
> * `Edge.removed_05` — no-deprecation since 2026-11-01
> * `Edge.removed_00.sub` — gone-with-parent of Edge.removed_00
> * `Mathlib.Ω.β₁` — odd-module n 2

<details><summary>Removed or renamed (45)</summary>

* `Mathlib.B.C` (11)
  * `Edge.removed_05`
  * `Edge.removed_01`
  * `Edge.removed_09`
  * `Edge.removed_13`
  * `Edge.removed_17`
  * `Edge.removed_21`
  * `Edge.removed_25`
  * `Edge.removed_29`
  * `Edge.removed_33`
  * `Edge.removed_37`
  * `Edge.removed_41`
* `Mathlib.A` (12)
  * `Edge.removed_00` _(and 1 declaration under it)_
  * `Edge.removed_04`
  * `Edge.removed_08`
  * `Edge.removed_12`
  * `Edge.removed_16`
  * `Edge.removed_20`
  * `Edge.removed_24`
  * `Edge.removed_28`
  * `Edge.removed_32`
  * `Edge.removed_36`
  * `Edge.removed_40`
  * `Edge.removed_44`
* `Mathlib.Old` (11)
  * `Edge.removed_02`
  * `Edge.removed_10`
  * `Edge.removed_14`
  * `Edge.removed_18`
  * `Edge.removed_22`
  * `Edge.removed_26`
  * `Edge.removed_30`
  * `Edge.removed_34`
  * `Edge.removed_38`
  * `Edge.removed_42`
  * `Edge.removed_06`
* `Mathlib.Unknown` (11)
  * `Edge.removed_03`
  * `Edge.removed_07`
  * `Edge.removed_11`
  * `Edge.removed_15`
  * `Edge.removed_19`
  * `Edge.removed_23`
  * _…and 5 more_

</details>

<details><summary>Modules deleted (2)</summary>

* `Mathlib.Gone`
* `Mathlib.Old`

</details>

<details><summary>New declarations (8)</summary>

* `Mathlib.A` (3)
  * `Foo.bar'`
  * `a+b`
  * `Edge.made_parent`
* `Mathlib.B.C` (1)
  * `x<y&z`
* `Mathlib.D` (1)
  * `ℝ.sqrt_two`
* `Mathlib.New` (2)
  * `weird name with spaces`
  * ``` ``tick`ed`` ```
* `Mathlib.Ω.β₁` (1)
  * `α_β₁`

</details>

<details><summary>New modules (2)</summary>

* `Mathlib.Ω.β₁`
* `Mathlib.New`

</details>

<details><summary>Modules split off (1)</summary>

* `Mathlib.New` — receives 42 moved declarations

</details>

<details><summary>Moved to another module (46)</summary>

* `Mathlib.Old` → `Mathlib.New`: 42 declarations
  `Edge.moved_00`, `Edge.moved_01`, `Edge.moved_02`, `Edge.moved_03`, `Edge.moved_04`, `Edge.moved_05`, `Edge.moved_06`, `Edge.moved_07`, `Edge.moved_08`, `Edge.moved_09`, `Edge.moved_10`, `Edge.moved_11`, `Edge.moved_12`, `Edge.moved_13`, `Edge.moved_14`, `Edge.moved_15`, `Edge.moved_16`, `Edge.moved_17`, `Edge.moved_18`, `Edge.moved_19`, `Edge.moved_20`, `Edge.moved_21`, `Edge.moved_22`, `Edge.moved_23`, `Edge.moved_24`, `Edge.moved_25`, `Edge.moved_26`, `Edge.moved_27`, `Edge.moved_28`, `Edge.moved_29`, `Edge.moved_30`, `Edge.moved_31`, `Edge.moved_32`, `Edge.moved_33`, `Edge.moved_34`, `Edge.moved_35`, `Edge.moved_36`, `Edge.moved_37`, `Edge.moved_38`, `Edge.moved_39`, _…and 2 more_
* `Mathlib.A` → `Mathlib.D`: 2 declarations
  `Edge.A_to_D_0`, `Edge.A_to_D_1`
* `Mathlib.B.C` → `Mathlib.A`: 2 declarations
  `Edge.C_to_A_0`, `Edge.C_to_A_1`

</details>

<details><summary>Kind changed (2)</summary>

* `Mathlib.A` (1)
  * `Edge.kind2` — was an axiom, now mystery
* `Mathlib.D` (1)
  * `Edge.kind` — was a definition, now a theorem

</details>

<details><summary>Odd (1)</summary>

* `Edge.odd` — n 3; xs ['a', "b'c", 'd"e']; o {'k': None, 't': True}; msg long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long long …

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

"""The old `#### Declarations diff` section: a `+NAME` / `-NAME` list of the declarations
removed and added, with their counts, as `declsDiff.py` wrote it before the delta. It renders
from the delta's `names`, never from its items, so nothing a feature claims can change it.

Moved unchanged from `declsDiff.py`, which still calls it. It is frozen, and goes once the new
comment replaces it; its sentences stay here rather than in a phrasebook.
"""

from __future__ import annotations

from .view import View

# Cap on how many `+NAME` / `-NAME` rows we splice into the rendered Markdown
# body. When the diff is longer, the body shows the first N rows and a
# "(showing first N of TOTAL lines)" note.
MAX_RENDERED_LINES = 200

# Newline-count threshold above which the `--with-heading` output wraps the
# section in `<details>`. Matches `PR_summary.yml`'s `wc -l > 15` heuristic for
# the declarations-diff part, so the post-build comment collapses the same way.
DETAILS_LINE_THRESHOLD = 15

# Characters that split a Markdown line when they appear inside a `+NAME`
# / `-NAME` row. We replace each with a visible backslash escape rather
# than dropping the name silently.
_LINE_BREAK_ESCAPES = {
    "\r": r"\r",
    "\n": r"\n",
    " ": r" ",  # Unicode LINE SEPARATOR
    " ": r" ",  # Unicode PARAGRAPH SEPARATOR
}


# The HTML-comment closer. The comment patcher delimits this section with
# HTML-comment markers (`<!-- DECLS_DIFF_LEAN_BEGIN/END -->`); a declaration
# name carrying a literal `-->` could otherwise forge the END marker and
# truncate the region when the patcher re-parses the comment. Every marker ends
# in `-->`, so escaping the closer defeats every forgery. The escaped form
# contains no `-->`, so re-escaping is a no-op.
_COMMENT_CLOSER = "-->"
_COMMENT_CLOSER_ESCAPE = r"--\>"


def compute_diff(ref: set[str], new: set[str]) -> list[tuple[str, str]]:
    """Return the sorted-by-name diff between `ref` and `new`.

    The result is a list of `(sign, name)` pairs where `sign` is `"+"` for
    names only in `new` and `"-"` for names only in `ref`. The pairs are
    sorted by `name` alone; the sign does not influence ordering.
    """
    pairs: list[tuple[str, str]] = [("+", n) for n in (new - ref)]
    pairs += [("-", n) for n in (ref - new)]
    pairs.sort(key=lambda p: p[1])
    return pairs


def sanitize(name: str) -> str:
    """Strip line-splitting characters from a declaration name before splicing
    into Markdown.

    A Lean `Name` is in principle any string (e.g. via `Name.mkSimple`).
    Names that contain `\\n` or `\\r` would otherwise split the rendered diff
    across multiple physical lines, only the first of which gets a leading
    `+`/`-` — the rest would be attacker-controlled raw Markdown. Likewise a
    name containing `-->` could forge the region's closing HTML-comment marker.
    """
    for ch, esc in _LINE_BREAK_ESCAPES.items():
        name = name.replace(ch, esc)
    return name.replace(_COMMENT_CLOSER, _COMMENT_CLOSER_ESCAPE)


def render_override(
    plus: int,
    minus: int,
    diff: list[tuple[str, str]],
    head_sha: str | None,
    with_heading: bool = False,
) -> str:
    """Render the Markdown body for the `#### Declarations diff` section.

    The body opens with a `> ✅` blockquote stamping the new-side SHA,
    follows with `**+N** new` / `**−M** removed` counts, and (when there
    are any differences) a ```diff fenced block containing the first
    `MAX_RENDERED_LINES` rows.

    With `with_heading=False` (the default) the heading and outer `<details>`
    wrap are the caller's responsibility. With `with_heading=True` the result
    is the complete section — `#### Declarations diff (Lean)` heading plus, when
    the body exceeds `DETAILS_LINE_THRESHOLD` newlines, a `<details>` wrap — so a
    consumer (the comment patcher) can splice it into the Lean region verbatim.
    """
    short_sha = head_sha[:7] if head_sha else None
    stamp = (
        f"> ✅ **Lean-aware diff** — post-build, computed from the Lean environment "
        f"(commit `{short_sha}`)."
        if short_sha
        else "> ✅ **Lean-aware diff** — post-build, computed from the Lean environment."
    )
    lines: list[str] = [
        stamp,
        "",
        f"* **+{plus}** new declarations",
        f"* **−{minus}** removed declarations",
    ]
    if plus == 0 and minus == 0:
        lines += ["", "_No declaration differences._"]
    else:
        total = len(diff)
        lines.append("")
        if total > MAX_RENDERED_LINES:
            lines += [
                f"_(showing first {MAX_RENDERED_LINES} of {total} lines)_",
                "",
            ]
        lines.append("```diff")
        for sign, name in diff[:MAX_RENDERED_LINES]:
            lines.append(f"{sign}{sanitize(name)}")
        lines.append("```")
    body = "\n".join(lines)
    if not with_heading:
        return body + "\n"
    if body.count("\n") > DETAILS_LINE_THRESHOLD:
        wrapped = "\n".join([
            "<details><summary>",
            "",
            "#### Declarations diff (Lean)",
            "",
            "</summary>",
            "",
            body,
            "",
            "</details>",
        ])
    else:
        wrapped = "\n".join(["#### Declarations diff (Lean)", "", body])
    return wrapped + "\n"


def rows(view: View) -> list[tuple[str, str]]:
    """The delta's names as the section's `(sign, name)` rows, sorted by name. The removed and
    the added share no name, so `compute_diff` merges them."""
    return compute_diff(set(view.names["removed"]), set(view.names["added"]))

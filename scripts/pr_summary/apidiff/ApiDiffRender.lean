import ApiDiffRender.Json
import ApiDiffRender.Sha256
import ApiDiffRender.Inline
import ApiDiffRender.View
import ApiDiffRender.Links
import ApiDiffRender.Phrasebook
import ApiDiffRender.Styles
import ApiDiffRender.Markdown
import ApiDiffRender.Text
import ApiDiffRender.Options

/-!
# The rendering library

What turns a delta into the PR comment's Markdown, or into text for a terminal. It imports only
`Init` and `Std`, so that `apidiff-render`, which the posting workflow runs, links nothing of
`Lean`: importing even `Lean.Data.Json` makes the binary 137 MB rather than 7 MB.

It reads the delta and nothing else, and it is trusted code run on untrusted data: the delta is
written in the PR's own CI job.
-/

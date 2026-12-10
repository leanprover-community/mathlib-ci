#!/usr/bin/env bash

# Choose the commit that the scheduled checks test on the newest Mathlib bump branch.
#
# Usage: choose_bump_commit.sh
#
# The newest bump branch is the `bump/v4.*.0` branch of `TARGET_REPO` with the highest version.
# On that branch, the script chooses the newest pushed commit that has a successful `ci / Build`
# check. Mathlib's CI uploads the oleans of such a commit to the cache.
#
# The outputs are written to stdout in the `GITHUB_OUTPUT` format:
# * `ref`: the bump branch, for example `bump/v4.38.0`.
# * `sha`: the chosen commit.
# * `description`: a line of Markdown for the Zulip report. It names the branch and says whether
#   the chosen commit is the newest pushed commit.
# Progress and errors are written to stderr. The script fails if `TARGET_REPO` has no bump branch,
# or if none of the 10 newest pushes to the branch has a successful build.
#
# Environment variables:
# * `TARGET_REPO` (default: `leanprover-community/mathlib4`): the repository to read.
# * `GH_TOKEN`: the token that `gh` uses.

set -euo pipefail

target_repo=${TARGET_REPO:-leanprover-community/mathlib4}

ref=$(git ls-remote --heads "https://github.com/${target_repo}.git" 'refs/heads/bump/v4.*.0' |
  sort -V -k2 | tail -n 1 | cut -f2)
ref=${ref#refs/heads/}
if [ -z "${ref}" ]; then
  echo "::error::${target_repo} has no bump/v4.*.0 branch." >&2
  exit 1
fi

# One `build.yml` run per push to the branch, newest first.
shas=$(gh run list -R "${target_repo}" --workflow build.yml --branch "${ref}" --event push \
  --limit 10 --json headSha --jq '.[].headSha')
if [ -z "${shas}" ]; then
  echo "::error::${target_repo} has no push build on ${ref}." >&2
  exit 1
fi

newer_pushes=0
for sha in ${shas}; do
  # A commit can have several `ci / Build` runs, for example when it is also on master.
  # They build the same tree, so one success is enough.
  conclusions=$(gh api "repos/${target_repo}/commits/${sha}/check-runs?check_name=ci%20%2F%20Build" \
    --jq '[.check_runs[].conclusion] | if any(. == "success") then "success" else join(",") end')
  echo "${sha}: ${conclusions:-no completed build}" >&2
  if [ "${conclusions}" = success ]; then
    echo "Testing ${ref}@${sha}" >&2
    echo "ref=${ref}"
    echo "sha=${sha}"
    # shellcheck disable=SC2016 # The backticks are literal Markdown.
    case "${newer_pushes}" in
      0) printf 'description=Branch `%s`: this is the newest pushed commit.\n' "${ref}" ;;
      1) printf 'description=⚠️ Branch `%s`: this is not the newest commit. 1 newer push has no successful build.\n' "${ref}" ;;
      *) printf 'description=⚠️ Branch `%s`: this is not the newest commit. %d newer pushes have no successful build.\n' "${ref}" "${newer_pushes}" ;;
    esac
    exit 0
  fi
  newer_pushes=$((newer_pushes + 1))
done
echo "::error::No recent commit on ${ref} has a successful build." >&2
exit 1

#!/usr/bin/env bash
# The API dump, from a mathlib checkout (the current directory, with the roots' oleans):
#
#   dump.sh OUT_DIR ROOT [ROOT ...]
#
# Builds the core, `apidump/`, a Lake package that needs only Lean, with the checkout's
# toolchain. Then runs, at once:
#
# * the core, compiled, which writes OUT_DIR/api.jsonl;
# * `apidumpMathlib.lean` under `lean --run`, which writes OUT_DIR/imports.json.
#
# Fails if either process fails, or unless `api.jsonl` and `imports.json` were both written.
# These are the files `dumpReasonableDecls.lean --out-dir` writes, as the same bytes.
set -euo pipefail

usage="usage: dump.sh OUT_DIR ROOT [ROOT ...]"
[ $# -ge 2 ] || { echo "$usage" >&2; exit 2; }
out=$1
shift
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
pkg="$here/apidump"

mkdir -p "$out"
rm -f "$out/api.jsonl" "$out/imports.json"
lake --dir "$pkg" build

# The Mathlib script imports the core's framework, so its oleans go ahead of the checkout's.
lean_path="$pkg/.lake/build/lib/lean:$(lake env printenv LEAN_PATH)"
lake env "$pkg/.lake/build/bin/apidump" --out-dir "$out" "$@" &
core=$!
LEAN_PATH="$lean_path" lake env lean --run "$here/apidumpMathlib.lean" --out-dir "$out" "$@" &
mathlib=$!
core_status=0 mathlib_status=0
wait "$core" || core_status=$?
wait "$mathlib" || mathlib_status=$?

failed=0
if [ "$core_status" -ne 0 ] || [ ! -s "$out/api.jsonl" ]; then
  echo "dump.sh: the core failed (exit $core_status) or wrote no api.jsonl" >&2
  failed=1
fi
if [ "$mathlib_status" -ne 0 ] || [ ! -s "$out/imports.json" ]; then
  echo "dump.sh: the Mathlib script failed (exit $mathlib_status) or wrote no imports.json" >&2
  failed=1
fi
exit "$failed"

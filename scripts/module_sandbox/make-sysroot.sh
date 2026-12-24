#!/usr/bin/env bash
# Create a Lean sysroot whose `bin/lean` is `lean-shim.py`. Lake uses it with the environment
#   LAKE_OVERRIDE_LEAN=true LEAN=SYSROOT/bin/lean
#
# Usage: make-sysroot.sh REAL_SYSROOT SYSROOT PACKAGE_DIR LIBRARY...
#
# `lean` can read the system, the toolchain, the build outputs of PACKAGE_DIR, the sources of
# each LIBRARY, and the files in the JSON list `Cache/unkeyed-inputs.json` of PACKAGE_DIR. In a
# package without that list, `lean` can read all of PACKAGE_DIR.
set -euo pipefail

here="$(dirname "$(readlink -f "$0")")"
real="$(readlink -f "$1")"
sysroot="$(readlink -m "$2")"
package="$(readlink -f "$3")"
shift 3

rm -rf -- "$sysroot"
mkdir -p "$sysroot"
ln -s "$real"/* "$sysroot"
ln -s "$real" "$sysroot/real-sysroot"
rm "$sysroot/bin"
mkdir "$sysroot/bin"
ln -s "$real"/bin/* "$sysroot/bin"
rm "$sysroot/bin/lean"
cp "$here/lean-shim.py" "$sysroot/bin/lean"
# Lake runs `leanir` only with the option `compiler.postponeCompile`. The shim does not confine
# it, so it must fail.
ln -sf /usr/bin/false "$sysroot/bin/leanir"
# The sandbox of the build job gives no access to the directory of the installed `landrun`.
cp "$(command -v landrun)" "$sysroot/bin/landrun"

inputs="$package/Cache/unkeyed-inputs.json"
{
  printf '%s\n' /usr /etc/timezone "$real" "$sysroot"
  if [ -e "$inputs" ]; then
    { printf '%s\n' .lake "$@" "${@/%/.lean}"; jq -r '.[]' "$inputs"; } | sed "s|^|$package/|"
  else
    echo "$package"
  fi
} > "$sysroot/read-paths"

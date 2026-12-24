#!/usr/bin/env bash
# Check that the sandbox works on this machine: in the Lake project `probe`, the module
# `Probe.Attacker` tries to change the outputs of `Probe.Victim`.
#
# Usage: run-probe.sh SYSROOT WORKDIR
#
# SYSROOT comes from `make-sysroot.sh`. The script replaces WORKDIR with a copy of `probe`.
set -euo pipefail

here="$(dirname "$(readlink -f "$0")")"
sysroot="$(readlink -f "$1")"
rm -rf -- "$2"
cp -R "$here/probe" "$2"
# The `get-mathlib-ci` action of mathlib4 makes the source of this copy read-only.
chmod -R u+w "$2"
cd "$2"

echo "== Without the sandbox, every attempt of Attacker succeeds"
PROBE_EXPECT=allowed lake build Probe.Attacker

echo "== In the sandbox, every attempt of Attacker fails"
rm -rf .lake/build Probe/Planted.lean
export LAKE_OVERRIDE_LEAN=true LEAN="$sysroot/bin/lean"
PROBE_EXPECT=denied lake build Probe.Attacker

echo "== The shim installs no symbolic link"
if lake build Probe.Symlinker > symlinker.log 2>&1; then
  echo "error: the build of Symlinker succeeded" >&2
  exit 1
fi
grep 'Too many levels of symbolic links' symlinker.log

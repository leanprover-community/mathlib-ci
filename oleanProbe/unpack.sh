#!/usr/bin/env bash
# PROBE: the base's oleans of the selected modules, from the cache's archives alone, with no
# checkout of the base (OLEAN_PLAN.md, P3).
#
#   unpack.sh LTARS DEST
#
# LTARS is `select.py`'s ltars.txt: `MODULE HASH` per line. Each archive is taken from
# MATHLIB_CACHE_DIR if it is there, and otherwise downloaded by name from the cache's public
# endpoint for master (cache.mathlib.org/mathlib4-master/f/HASH.ltar), 32 at a time, then
# unpacked under DEST, so that DEST/.lake/build/lib/lean holds the modules' artifacts. Prints the archives' count, bytes and time. Run it from a mathlib checkout, whose
# toolchain's `leantar` reads the archives, or set LEANTAR.
set -euo pipefail
export PATH="$HOME/.elan/bin:$PATH"
[ $# -eq 2 ] || { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
LTARS=$1 DEST=$2
: "${MATHLIB_CACHE_DIR:?set MATHLIB_CACHE_DIR}"
URL=${CACHE_URL:-https://cache.mathlib.org/mathlib4-master/f}
LEANTAR=${LEANTAR:-$(lean --print-prefix)/bin/leantar}
mkdir -p "$DEST/ltar"
t0=$(python3 -c 'import time; print(time.time())')
fetched=0 local=0
: >"$DEST/fetch.cfg"
while read -r mod hash; do
  f="$MATHLIB_CACHE_DIR/$hash.ltar"
  if [ -f "$f" ]; then
    cp "$f" "$DEST/ltar/"; local=$((local + 1))
  else
    printf 'url = "%s/%s.ltar"\noutput = "%s/ltar/%s.ltar"\n' "$URL" "$hash" "$DEST" "$hash" >>"$DEST/fetch.cfg"
    fetched=$((fetched + 1))
  fi
done <"$LTARS"
# All downloads in one curl, up to 32 at a time.
if [ "$fetched" -gt 0 ]; then
  curl -sfL --retry 3 --parallel --parallel-max 32 -K "$DEST/fetch.cfg"
fi
t1=$(python3 -c 'import time; print(time.time())')
( cd "$DEST" && find ltar -name '*.ltar' | "$LEANTAR" -x -f - )
t2=$(python3 -c 'import time; print(time.time())')
bytes=$(find "$DEST/ltar" -name '*.ltar' -exec cat {} + | wc -c | tr -d ' ')
python3 - "$local" "$fetched" "$bytes" "$t0" "$t1" "$t2" <<'EOF'
import sys
l, f, b, t0, t1, t2 = sys.argv[1:]
print(f"{int(l) + int(f)} archives ({l} from MATHLIB_CACHE_DIR, {f} downloaded), "
      f"{int(b) / 1e6:.1f} MB; fetch {float(t1) - float(t0):.2f} s, unpack {float(t2) - float(t1):.2f} s")
EOF

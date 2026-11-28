#!/usr/bin/env python3
"""PROBE: master's hash list, and selection from it as CI would do it (`OLEAN_PLAN.md`, P3, P4).

    hashlist.py make BASE.json OUT.tsv
    hashlist.py select LIST.tsv WT OUT_DIR

`make` writes the list a master build would publish, from an `oleanHashes.py snapshot`: one
line per module, `MODULE OLEAN_HASH ARCHIVE`, where OLEAN_HASH is Lake's `.olean.hash` of the
public `.olean` and ARCHIVE is the cache's name for the module's archive.

`select` is the PR's side, with only that list and the head's oleans: for each module with a
source file under WT/Mathlib, it reads Lake's `.olean.hash` beside its public `.olean`, and
writes OUT_DIR/modules.txt (the modules whose hash differs from the list's, or which only one
side has) and OUT_DIR/ltars.txt (`MODULE ARCHIVE` for those the base has, for `unpack.sh`).
With `--all`, every module the list has is selected: the worst case.
"""
import json
import os
import sys


def make(bj, out):
    base = json.load(open(bj))
    with open(out, "w") as f:
        for m in sorted(base):
            o = base[m].get(".olean")
            if o:
                f.write(f"{m}\t{o['lake']}\t{base[m]['ltar']}\n")
    print(f"{len(base)} modules, {os.path.getsize(out)} bytes")


def select(lst, wt, out, all_=False):
    listed = {}
    for line in open(lst):
        m, h, a = line.split()
        listed[m] = (h, a)
    # The head's modules are those with a source file: a reused build directory can hold
    # oleans of modules that no longer exist.
    lib = os.path.join(wt, ".lake/build/lib/lean")
    head = {}
    for root, _, files in os.walk(os.path.join(wt, "Mathlib")):
        for f in files:
            if f.endswith(".lean"):
                rel = os.path.relpath(os.path.join(root, f), wt)[: -len(".lean")]
                p = os.path.join(lib, rel + ".olean.hash")
                head[rel.replace(os.sep, ".")] = open(p).read().strip() if os.path.exists(p) else None
    mods = sorted(set(listed) | set(head))
    if all_:
        sel = sorted(listed)
    else:
        sel = [m for m in mods if (listed.get(m) or (None,))[0] != head.get(m)]
    with open(f"{out}/modules.txt", "w") as f:
        f.writelines(m + "\n" for m in sel)
    with open(f"{out}/ltars.txt", "w") as f:
        f.writelines(f"{m} {listed[m][1]}\n" for m in sel if m in listed)
    print(f"{len(listed)} modules listed, {len(head)} at the head; selected {len(sel)}")


if __name__ == "__main__":
    cmd, *rest = sys.argv[1:]
    if cmd == "make":
        make(*rest)
    else:
        all_ = "--all" in rest
        select(*[r for r in rest if r != "--all"], all_=all_)

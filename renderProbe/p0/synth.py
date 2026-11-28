#!/usr/bin/env python3
"""A synthetic delta shaped like an empty base against all of `Mathlib`, for timing a renderer.

    synth.py OUT.json [SEED]

`everything.json`, the delta of an empty base against #44270's head at names' fields, is 113 MB:
366,199 items, of which 76,117 new declarations are listed and 276,213 folded under them,
8,595 new modules, 5,274 auxiliary declarations, and 357,604 locations. This writes one of
about the same shape from a seeded generator, as `apidiff compare` writes a delta (`indent=1`),
so that a runner needs neither the dumps nor the engine. With the default seed it is 114 MB:
358,076 items, of which 82,204 are listed and 262,097 folded, 8,595 modules, 5,180 auxiliary
declarations and 349,481 locations, and its sha256 begins `f122a55b`. One module in twenty is
outside the PR's diff, so that links at a commit are made too.
"""
import json
import random
import sys

SYL = ["al", "ge", "bra", "to", "po", "lo", "gy", "mea", "sure", "the", "ory", "ring", "field",
       "mod", "ule", "lin", "ear", "map", "cat", "e", "gory", "top", "or", "der", "set", "fin",
       "nat", "int", "real", "comp", "lex", "ana", "lysis", "group", "mon", "oid", "ideal"]


def word(r: random.Random, lo: int, hi: int, cap: bool) -> str:
    w = "".join(r.choice(SYL) for _ in range(r.randint(lo, hi)))
    return w.capitalize() if cap else w


def main(out: str, seed: int = 44270) -> None:
    r = random.Random(seed)
    modules: dict[str, dict] = {"Mathlib": {"side": "head", "changed": True}}
    locations: dict[str, dict] = {}
    added: list[dict] = []
    aux: list[dict] = []
    mods = ["Mathlib"]
    while len(mods) < 8595:
        m = "Mathlib." + ".".join(word(r, 2, 4, True) for _ in range(r.randint(2, 4)))
        if m in modules:
            continue
        mods.append(m)
        modules[m] = {"side": "head", "changed": r.random() > 0.05}
    for m in mods[1:]:
        n = max(1, min(600, int(r.lognormvariate(3.22, 1.0))))
        ns = word(r, 2, 4, True)
        line = 10
        parent = None
        for i in range(n):
            name = f"{ns}.{word(r, 2, 6, False)}_{word(r, 1, 3, False)}{i}"
            line += r.randint(1, 30)
            locations[name] = {"m": m, "l": line, "side": "head"}
            if parent is not None and r.random() < 0.78:
                parent["children"]["sub"].append(name)
                added.append({"cls": "added", "name": name, "under": parent["name"],
                              "fold": "sub", "by": "names.leftovers"})
            else:
                parent = {"cls": "added", "name": name, "children": {"sub": []},
                          "by": "names.leftovers"}
                added.append(parent)
            if r.random() < 0.015:
                a = name + ".congr_simp"
                locations[a] = {"m": m, "l": None, "side": "head"}
                aux.append({"cls": "aux", "name": a, "data": {"change": "added"},
                            "by": "names.leftovers"})
    for it in added:
        if "children" in it and not it["children"]["sub"]:
            del it["children"]
    added.sort(key=lambda it: it["name"])
    aux.sort(key=lambda it: it["name"])
    items = added + [{"cls": "mod-added", "name": m, "module": True, "by": "names.new_modules"}
                     for m in sorted(mods)] + aux
    n = len(locations)
    delta = {
        "schema": 1,
        "fields": ["k", "m", "rs"],
        "coverage": [{"what": w, "compared": c} for w, c in [
            ("names", True), ("modules", True), ("kinds", True), ("deprecations", False),
            ("statements", False), ("definition bodies", False)]]
        + [{"what": "theorem proofs", "compared": False, "api": False}]
        + [{"what": w, "compared": False} for w in
           ["attributes", "docstrings", "`protected` and `meta`"]],
        "shape": ["additions"],
        "counts": {"base": 0, "head": n, "removed": 0, "added": n},
        "dropped": {},
        "classes": {
            "added": {"title": "new declarations", "component": "additions", "style": "list",
                      "count": ["new declaration", "new declarations"]},
            "mod-added": {"title": "new modules", "component": "additions", "style": "list",
                          "count": ["new module", "new modules"]},
            "aux": {"title": "auxiliary declarations realised on demand", "component": None,
                    "style": "noise"}},
        "links": [],
        "items": items,
        "context": {"locations": locations, "modules": modules, "renamed": {}},
    }
    with open(out, "w") as fh:
        json.dump(delta, fh, indent=1, ensure_ascii=False)
        fh.write("\n")


if __name__ == "__main__":
    main(sys.argv[1], *(int(a) for a in sys.argv[2:3]))

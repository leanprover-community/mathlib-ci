#!/usr/bin/python3 -I
"""Print the value of MODULE_SANDBOX_READ_PATHS (see `lean-shim.py`) for a build of the given
library roots.

Usage: read-paths.py SHIM_SYSROOT PACKAGE_DIR ROOT...

`lean` gets read access to:
  * the system libraries and the toolchain;
  * the shim sysroot;
  * the build outputs and the dependencies (`PACKAGE_DIR/.lake`);
  * the sources of each library ROOT (`ROOT.lean` and `ROOT/`);
  * each path in `PACKAGE_DIR/Cache/unkeyed-inputs.json`.
It gets no access to the rest of PACKAGE_DIR.

`Cache/unkeyed-inputs.json` is a JSON list of the files outside the Lean sources that
modules read. A checkout without that file does not declare what its modules read. For
such a checkout, `lean` gets read access to all of PACKAGE_DIR.
"""

import json
import os
import sys


def declared_paths(inputs_file):
    """The paths in the unkeyed inputs file, or None if the file does not exist."""
    if not os.path.exists(inputs_file):
        return None
    with open(inputs_file, encoding="utf-8") as f:
        paths = json.load(f)
    if not isinstance(paths, list) or not all(isinstance(p, str) for p in paths):
        sys.exit(f"{inputs_file}: must be a JSON list of strings")
    for path in paths:
        # The output joins the paths with `:`, so a path has no `:`.
        if os.path.isabs(path) or ":" in path or not set(path.split("/")).isdisjoint({"", ".", ".."}):
            sys.exit(f"{inputs_file}: not a path inside the repository: {path!r}")
    return paths


def main():
    if len(sys.argv) < 3:
        sys.exit("usage: read-paths.py SHIM_SYSROOT PACKAGE_DIR ROOT...")
    shim = os.path.realpath(sys.argv[1])
    pkg = os.path.realpath(sys.argv[2])
    paths = ["/usr", "/etc/timezone", os.path.realpath(os.path.join(shim, "real-sysroot")), shim]
    declared = declared_paths(os.path.join(pkg, "Cache", "unkeyed-inputs.json"))
    if declared is None:
        paths.append(pkg)
    else:
        paths.append(os.path.join(pkg, ".lake"))
        for root in sys.argv[3:]:
            paths += [os.path.join(pkg, root + ".lean"), os.path.join(pkg, root)]
        paths += [os.path.join(pkg, p) for p in declared]
    print(":".join(paths))


if __name__ == "__main__":
    main()

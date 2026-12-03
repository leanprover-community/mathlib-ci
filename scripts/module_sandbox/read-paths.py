#!/usr/bin/python3 -I
"""Print the value of MODULE_SANDBOX_READ_PATHS (see `lean-shim.py`) for a build of the given
library roots.

Usage: read-paths.py SHIM_SYSROOT PACKAGE_DIR ROOT...

`lean` gets read access to:
  * the system libraries and the toolchain;
  * the shim sysroot;
  * the build outputs and the dependencies (`PACKAGE_DIR/.lake`);
  * the sources of each library ROOT (`ROOT.lean` and `ROOT/`);
  * each `embedded` and `read` path in `PACKAGE_DIR/external-inputs.json`.
It gets no access to the rest of PACKAGE_DIR.

The `read` field lists the files that modules read and that the `embedded` field does
not list. A checkout whose `external-inputs.json` has no `read` field does not declare
what its modules read. For such a checkout, `lean` gets read access to all of PACKAGE_DIR.
"""

import json
import os
import sys


def declared_paths(inputs_file):
    """The `embedded` and `read` paths of the external inputs file.

    Returns None if the file does not exist or has no `read` field.
    """
    if not os.path.exists(inputs_file):
        return None
    with open(inputs_file, encoding="utf-8") as f:
        inputs = json.load(f)
    if not isinstance(inputs, dict):
        sys.exit(f"{inputs_file}: must be a JSON object")
    if "read" not in inputs:
        return None
    paths = []
    for field in ("embedded", "read"):
        entries = inputs.get(field)
        if not isinstance(entries, list) or not all(isinstance(e, str) for e in entries):
            sys.exit(f"{inputs_file}: `{field}` must be a list of strings")
        paths += entries
    for path in paths:
        if not path or os.path.isabs(path) or ".." in path.split("/"):
            sys.exit(f"{inputs_file}: not a path inside the repository: {path!r}")
    return paths


def main():
    if len(sys.argv) < 3:
        sys.exit("usage: read-paths.py SHIM_SYSROOT PACKAGE_DIR ROOT...")
    shim = os.path.realpath(sys.argv[1])
    pkg = os.path.realpath(sys.argv[2])
    paths = ["/usr", "/etc/timezone", os.path.realpath(os.path.join(shim, "real-sysroot")), shim]
    declared = declared_paths(os.path.join(pkg, "external-inputs.json"))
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

#!/usr/bin/python3 -I
"""Run `lean` in a sandbox of its own.

Lake runs this script in place of `lean` (see `make-sysroot.sh`). In the sandbox, `lean` can
read the paths in the file `read-paths` of the sysroot, and it can write one private directory
only. After `lean` exits, this script copies the outputs of the module from that directory to
the paths that Lake asked for.

Thus the code that runs while a module elaborates can change the outputs of that module only.
"""

import os
import shutil
import sys
import tempfile

SYSROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# `lean` derives the paths of these outputs from the path `M.olean` of the option `-o`.
DERIVED = (".olean.server", ".olean.private", ".ir", ".ir.sig")


def install(src, dst):
    """Copy the output `src`, if `lean` wrote it, to a new file `dst`.

    `lean` controls `src`, so a symbolic link there is an error. `dst` is a new file, so a
    process that outlives `lean` has no access to it.
    """
    try:
        fd = os.open(src, os.O_RDONLY | os.O_NOFOLLOW)
    except FileNotFoundError:
        return
    if os.path.lexists(dst):
        os.unlink(dst)
    with open(fd, "rb") as fsrc, open(dst, "xb") as fdst:
        shutil.copyfileobj(fsrc, fdst)


def main():
    argv = sys.argv[1:]
    if argv == ["--print-prefix"]:
        # Lake runs `bin/lean` of the sysroot that this prints.
        print(SYSROOT)
        return 0

    with open(os.path.join(SYSROOT, "read-paths"), encoding="utf-8") as f:
        read_paths = f.read().splitlines()
    scratch_root = os.path.join(os.getcwd(), ".lake", "module-sandbox")
    os.makedirs(scratch_root, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=scratch_root, ignore_cleanup_errors=True) as scratch:
        # Point each output option at the scratch directory. An output path that this loop
        # does not know stays read-only for `lean`.
        args, outputs = [], []
        for option, arg in zip([None, *argv], argv):
            if option in ("-o", "-i", "-c", "-b"):
                directory, name = os.path.split(arg)
                names = [name]
                if option == "-o":
                    names += [name.removesuffix(".olean") + suffix for suffix in DERIVED]
                outputs += [(os.path.join(scratch, n), os.path.join(directory, n)) for n in names]
                arg = os.path.join(scratch, name)
            args.append(arg)

        landrun = [os.path.join(SYSROOT, "bin", "landrun")]
        for path in read_paths:
            if os.path.exists(path):
                landrun += ["--rox", path]
        landrun += ["--rw", "/dev/null", "--ro", "/dev/urandom", "--rw", scratch]
        for name in os.environ:
            landrun += ["--env", name]
        lean = os.path.join(os.path.realpath(os.path.join(SYSROOT, "real-sysroot")), "bin", "lean")
        status = os.spawnv(os.P_WAIT, landrun[0], [*landrun, "--", lean, *args])

        for src, dst in outputs:
            install(src, dst)
    return status if status >= 0 else 128 - status


if __name__ == "__main__":
    sys.exit(main())

"""Fixtures for the module sandbox suite.

`sandbox` builds a shim sysroot with `make-sysroot.sh` around a fake Lean toolchain and
a fake `landrun`. The fake `landrun` records its arguments, with the command after `--`,
and runs that command without a sandbox, so the suite checks what the shim does around `landrun`: the
command line it builds, the outputs it installs, and the exit code. The real sandbox is
checked by `run-probe.sh` in mathlib4's CI.
"""

from __future__ import annotations

import os
import subprocess
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).resolve().parents[2] / "scripts" / "module_sandbox"

# Writes each output that the arguments name, as `lean` does. FAKE_LEAN_MODE selects a
# failure: `fail` exits with code 3 after it writes, `symlink` leaves a symbolic link in
# place of a derived output, `symlink-dir` replaces the directory of the `-o` output
# with a symbolic link to FAKE_LEAN_OTHER_DIR.
FAKE_LEAN = r"""#!/usr/bin/env python3
import os, sys
args = sys.argv[1:]
if args[:1] == ["--githash"]:
    print("fake"); sys.exit(0)
mode = os.environ.get("FAKE_LEAN_MODE", "")
for i, arg in enumerate(args):
    if arg in ("-o", "-i", "-c"):
        with open(args[i + 1], "w") as f:
            f.write(f"{arg} from {args[0]}\n")
        if arg == "-o":
            derived = args[i + 1] + ".server"
            if mode == "symlink":
                os.symlink("/etc/hostname", derived)
            else:
                with open(derived, "w") as f:
                    f.write("server\n")
        if arg == "-o" and mode == "symlink-dir":
            directory = os.path.dirname(args[i + 1])
            os.rename(directory, directory + ".moved")
            os.symlink(os.environ["FAKE_LEAN_OTHER_DIR"], directory)
sys.exit(3 if mode == "fail" else 0)
"""

FAKE_LANDRUN = r"""#!/usr/bin/env python3
import os, sys
args = sys.argv[1:]
split = args.index("--")
with open(os.environ["FAKE_LANDRUN_LOG"], "w") as f:
    f.write("\n".join(args))
os.execv(args[split + 1], args[split + 1:])
"""


class Sandbox:
    def __init__(self, tmp_path: Path) -> None:
        self.root = tmp_path
        real = tmp_path / "real-toolchain"
        (real / "bin").mkdir(parents=True)
        (real / "lib").mkdir()
        self._script(real / "bin" / "lean", FAKE_LEAN)
        self._script(real / "bin" / "leanir", "#!/bin/sh\nexit 0\n")
        self._script(real / "bin" / "lake", "#!/bin/sh\nexit 0\n")
        landrun = tmp_path / "fake-landrun"
        self._script(landrun, FAKE_LANDRUN)
        self.real = real
        self.shim = tmp_path / "shim-sysroot"
        subprocess.run(
            ["bash", str(SCRIPTS / "make-sysroot.sh"), str(real), str(self.shim)],
            check=True, capture_output=True, env={**os.environ, "LANDRUN": str(landrun)},
        )
        self.work = tmp_path / "work"
        self.out = self.work / ".lake" / "build" / "lib" / "lean" / "Probe"
        self.out.mkdir(parents=True)
        self.landrun_log = tmp_path / "landrun.log"

    @staticmethod
    def _script(path: Path, content: str) -> None:
        path.write_text(content)
        path.chmod(0o755)

    def lean(self, *args: str, **env: str) -> subprocess.CompletedProcess[str]:
        """Run the shim `lean` in the work directory."""
        full_env = {
            **os.environ,
            "MODULE_SANDBOX_READ_PATHS": f"/usr:{self.root}/does-not-exist:{self.real}",
            "FAKE_LANDRUN_LOG": str(self.landrun_log),
            **env,
        }
        return subprocess.run(
            [str(self.shim / "bin" / "lean"), *args],
            cwd=self.work, env=full_env, capture_output=True, text=True,
        )

    def landrun_args(self) -> list[str]:
        """The arguments of `landrun`, before the `--`."""
        args = self.landrun_log.read_text().split("\n")
        return args[: args.index("--")]

    def lean_args(self) -> list[str]:
        """The command that `landrun` ran: the real `lean` and its arguments."""
        args = self.landrun_log.read_text().split("\n")
        return args[args.index("--") + 1 :]


@pytest.fixture
def sandbox(tmp_path: Path) -> Sandbox:
    return Sandbox(tmp_path)


@pytest.fixture
def read_paths_script() -> Path:
    return SCRIPTS / "read-paths.py"

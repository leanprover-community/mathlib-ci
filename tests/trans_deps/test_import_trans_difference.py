"""Check the base branch used by the PR summary's import table."""

import os
import subprocess
from pathlib import Path


def test_remote_bump_base(tmp_path: Path, script_path: Path) -> None:
    def git(*args: str) -> None:
        subprocess.run(["git", *args], cwd=tmp_path, check=True)

    def add_module(name: str, source: str) -> None:
        (tmp_path / "Mathlib" / f"{name}.lean").write_text(source)
        git("add", "Mathlib")
        git("commit", "-qm", name)

    git("init", "-q", "-b", "master")
    git("config", "user.name", "Test")
    git("config", "user.email", "test@example.org")
    git("config", "commit.gpgsign", "false")
    (tmp_path / "Mathlib").mkdir()
    add_module("A", "")
    git("switch", "--detach")
    add_module("B", "import Mathlib.A\n")
    git("update-ref", "refs/remotes/origin/bump/test", "HEAD")
    add_module("C", "import Mathlib.B\n")

    def check_report() -> None:
        report = subprocess.check_output(
            [script_path.with_name("import_trans_difference.sh")],
            cwd=tmp_path,
            env={**os.environ, "PR_BASE_REF": "bump/test"},
            text=True,
        )
        assert "`Mathlib.C` (new file)" in report
        assert "`Mathlib.B`" not in report

    check_report()  # Only the remote-tracking branch exists.
    git("branch", "bump/test", "master")
    check_report()  # A stale local branch must not change the comparison.

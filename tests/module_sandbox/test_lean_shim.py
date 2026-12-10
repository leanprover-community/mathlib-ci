"""The shim `lean`: what it passes to `landrun` and what it installs afterwards."""

from __future__ import annotations

import os


def _compile(sandbox, module: str = "Foo", **env: str):
    return sandbox.lean(
        f"Probe/{module}.lean",
        "-o", str(sandbox.out / f"{module}.olean"),
        "-i", str(sandbox.out / f"{module}.ilean"),
        "-c", str(sandbox.out / f"{module}.c"),
        "--json",
        **env,
    )


def test_installs_the_outputs_that_lean_wrote(sandbox) -> None:
    result = _compile(sandbox)
    assert result.returncode == 0, result.stderr
    assert (sandbox.out / "Foo.olean").read_text() == "-o from Probe/Foo.lean\n"
    assert (sandbox.out / "Foo.ilean").read_text() == "-i from Probe/Foo.lean\n"
    assert (sandbox.out / "Foo.c").read_text() == "-c from Probe/Foo.lean\n"
    # `lean` derives this file from the `-o` path.
    assert (sandbox.out / "Foo.olean.server").read_text() == "server\n"
    assert sorted(p.name for p in sandbox.out.iterdir()) == [
        "Foo.c", "Foo.ilean", "Foo.olean", "Foo.olean.server",
    ]


def test_lean_writes_to_a_private_directory_only(sandbox) -> None:
    _compile(sandbox)
    args = sandbox.landrun_args()
    scratch_root = sandbox.work / ".lake" / "module-sandbox"
    writable = [args[i + 1] for i, a in enumerate(args) if a == "--rw"]
    assert len(writable) == 2 and writable[0] == "/dev/null"
    assert os.path.dirname(writable[1]) == str(scratch_root)
    # Every output path that `lean` received is inside that directory.
    assert not any(str(sandbox.out) in a for a in args)
    # The private directory is removed after the outputs are installed.
    assert list(scratch_root.iterdir()) == []


def test_read_paths_become_read_only_rules(sandbox) -> None:
    _compile(sandbox)
    args = sandbox.landrun_args()
    readable = [args[i + 1] for i, a in enumerate(args) if a == "--rox"]
    # A path that does not exist is left out.
    assert readable == ["/usr", str(sandbox.real)]


def test_extra_landrun_arguments_come_first(sandbox) -> None:
    _compile(sandbox, MODULE_SANDBOX_LANDRUN_ARGS="--best-effort")
    assert sandbox.landrun_args()[0] == "--best-effort"


def test_keeps_the_exit_code_of_lean(sandbox) -> None:
    result = _compile(sandbox, FAKE_LEAN_MODE="fail")
    assert result.returncode == 3
    # Lake decides what a failed build means; the shim still installs what exists.
    assert (sandbox.out / "Foo.olean").exists()


def test_refuses_a_symbolic_link_as_an_output(sandbox) -> None:
    result = _compile(sandbox, FAKE_LEAN_MODE="symlink")
    assert result.returncode == 97
    assert "output is not a regular file: Foo.olean.server" in result.stderr
    assert not os.path.lexists(sandbox.out / "Foo.olean.server")


def test_reads_no_output_through_a_replaced_directory(sandbox) -> None:
    other = sandbox.root / "other"
    other.mkdir()
    (other / "Foo.olean").write_text("a file that lean cannot read\n")
    result = _compile(sandbox, FAKE_LEAN_MODE="symlink-dir", FAKE_LEAN_OTHER_DIR=str(other))
    assert result.returncode == 0, result.stderr
    assert (sandbox.out / "Foo.olean").read_text() == "-o from Probe/Foo.lean\n"


def test_fails_without_read_paths(sandbox) -> None:
    result = _compile(sandbox, MODULE_SANDBOX_READ_PATHS="")
    assert result.returncode == 98
    assert list(sandbox.out.iterdir()) == []


def test_reports_the_shim_sysroot_as_the_prefix(sandbox) -> None:
    result = sandbox.lean("--print-prefix")
    assert result.stdout.strip() == str(sandbox.shim.resolve())


def test_the_shim_sysroot_refuses_leanir(sandbox) -> None:
    assert os.path.islink(sandbox.shim / "bin" / "lake")
    assert not os.path.islink(sandbox.shim / "bin" / "leanir")
    assert os.system(f"{sandbox.shim / 'bin' / 'leanir'} 2>/dev/null") >> 8 == 96

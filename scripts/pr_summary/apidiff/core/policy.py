"""A project's profile: which roots are dumped, and which features run, in which order.

Read from `profiles/PROJECT.toml`. In CI the profile comes from mathlib-ci's checkout, never
from the PR, since the workflow that reads it edits the comment.
"""

from __future__ import annotations

import tomllib
from dataclasses import dataclass
from pathlib import Path

PROFILES = Path(__file__).resolve().parent.parent / "profiles"


class ProfileError(ValueError):
    pass


@dataclass
class Profile:
    name: str
    roots: list[str]
    features: list[str]


def load_profile(name_or_path: str) -> Profile:
    path = Path(name_or_path)
    if not path.suffix:
        path = PROFILES / f"{name_or_path}.toml"
    try:
        data = tomllib.loads(path.read_text())
    except (OSError, tomllib.TOMLDecodeError) as e:
        raise ProfileError(f"{path}: {e}") from None
    return Profile(path.stem, list(data.get("roots", [])), list(data.get("features", [])))

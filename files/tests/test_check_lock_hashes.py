import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPT = Path(__file__).parents[2] / "scripts" / "check-lock-hashes.sh"
SHELLS = ["sh", "dash"]


def lock(*hashes):
    """A lock file with one provider block per count of h1 hashes."""
    block = (
        'provider "registry.terraform.io/hashicorp/p{}" {{\n  hashes = [\n{}  ]\n}}\n'
    )
    return "".join(
        block.format(n, '    "h1:x=",\n' * count) for n, count in enumerate(hashes)
    )


def check(shell, *locks):
    if not shutil.which(shell):
        pytest.skip(f"{shell} is not installed")
    return subprocess.run(
        [shell, str(SCRIPT), *map(str, locks)], capture_output=True, text=True
    )


@pytest.mark.parametrize("shell", SHELLS)
def test_a_lock_with_three_hashes_per_provider_passes(shell, tmp_path):
    path = tmp_path / "lock.hcl"
    path.write_text(lock(3, 3))
    assert check(shell, path).returncode == 0


@pytest.mark.parametrize("shell", SHELLS)
@pytest.mark.parametrize("hashes", [(3, 0), (6, 0), (3, 2)])
def test_a_provider_with_too_few_hashes_fails(shell, hashes, tmp_path):
    short = tmp_path / "short.hcl"
    short.write_text(lock(*hashes))
    full = tmp_path / "full.hcl"
    full.write_text(lock(3))
    result = check(shell, short, full)
    assert result.returncode == 1
    assert f"::error file={short}::" in result.stdout
    assert f"hashicorp/p1, found {hashes[1]}" in result.stdout
    assert "hashicorp/p0" not in result.stdout


@pytest.mark.parametrize("shell", SHELLS)
def test_a_lock_without_providers_fails(shell, tmp_path):
    empty = tmp_path / "empty.hcl"
    empty.write_text("")
    result = check(shell, empty)
    assert result.returncode == 1
    assert f"::error file={empty}::" in result.stdout


@pytest.mark.parametrize("shell", SHELLS)
def test_an_unreadable_lock_fails(shell, tmp_path):
    result = check(shell, tmp_path / "missing.hcl")
    assert result.returncode == 2
    assert "cannot read" in result.stderr

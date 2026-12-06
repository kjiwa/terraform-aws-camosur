import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPT = Path(__file__).parents[2] / "scripts" / "check-lock-hashes.sh"
SHELLS = ["sh", "dash"]


def lock(providers, hashes):
    block = 'provider "registry.terraform.io/hashicorp/p{}" {{\n  hashes = [\n'
    text = "".join(block.format(n) + "  ]\n}\n" for n in range(providers))
    return text + '    "h1:x=",\n' * hashes


def check(shell, *locks):
    if not shutil.which(shell):
        pytest.skip(f"{shell} is not installed")
    return subprocess.run(
        [shell, str(SCRIPT), *map(str, locks)], capture_output=True, text=True
    )


@pytest.mark.parametrize("shell", SHELLS)
def test_a_lock_with_three_hashes_per_provider_passes(shell, tmp_path):
    path = tmp_path / "lock.hcl"
    path.write_text(lock(2, 6))
    assert check(shell, path).returncode == 0


@pytest.mark.parametrize("shell", SHELLS)
@pytest.mark.parametrize("hashes", [0, 5])
def test_a_lock_with_too_few_hashes_fails(shell, hashes, tmp_path):
    short = tmp_path / "short.hcl"
    short.write_text(lock(2, hashes))
    full = tmp_path / "full.hcl"
    full.write_text(lock(1, 3))
    result = check(shell, short, full)
    assert result.returncode == 1
    assert f"::error file={short}::" in result.stdout
    assert f"found {hashes}" in result.stdout


@pytest.mark.parametrize("shell", SHELLS)
def test_an_unreadable_lock_fails(shell, tmp_path):
    result = check(shell, tmp_path / "missing.hcl")
    assert result.returncode == 2
    assert "cannot read" in result.stderr

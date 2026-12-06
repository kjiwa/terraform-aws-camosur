import os
import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPT = Path(__file__).parents[2] / "scripts" / "install-terraform-docs.sh"
SHELLS = ["sh", "dash"]
CURL = """#!/bin/sh
set -eu
while [ "$1" != -o ]; do shift; done
printf 'not the release archive\\n' >"$2"
"""


@pytest.mark.parametrize("shell", SHELLS)
@pytest.mark.parametrize("curl", [CURL, "#!/bin/sh\nexit 22\n"], ids=["junk", "fails"])
def test_a_bad_download_installs_nothing(shell, curl, tmp_path):
    if not shutil.which(shell):
        pytest.skip(f"{shell} is not installed")
    stub = tmp_path / "stub" / "curl"
    stub.parent.mkdir()
    stub.write_text(curl)
    stub.chmod(0o755)
    target = tmp_path / "bin"
    result = subprocess.run(
        [shell, str(SCRIPT), str(target)],
        capture_output=True,
        text=True,
        env=os.environ | {"PATH": f"{stub.parent}:{os.environ['PATH']}"},
    )
    assert result.returncode != 0
    assert not target.exists()

import re
import shutil
import subprocess
from pathlib import Path

import pytest

FILES = Path(__file__).parent.parent
TEMPLATE = FILES / "user_data.sh.tftpl"
SCRIPT = FILES / "boot.sh"
SHELLS = ["sh", "dash"]
STEPS = ["associate_eip", "complete_hook"]

CURL = """#!/bin/sh
printf 'curl %s\\n' "$*" >>"$STUB_LOG"
for _curl_url in "$@"; do :; done
case "$_curl_url" in
  *"${STUB_CURL_FAILS:-no-such-path}"*) exit 28 ;;
esac
printf 'i-0123456789abcdef0'
"""

AWS = """#!/bin/sh
printf 'aws %s\\n' "$*" >>"$STUB_LOG"
"""

NOOP = """#!/bin/sh
exit 0
"""

SYSTEMCTL = """#!/bin/sh
printf 'systemctl %s\\n' "$*" >>"$STUB_LOG"
"""

STUBS = {"curl": CURL, "aws": AWS, "sleep": NOOP, "tee": NOOP, "systemctl": SYSTEMCTL}


def functions():
    """The user data as Terraform joins it, without its call to main."""
    assignments = re.sub(r"\$\{[a-z_]+\}", "value", TEMPLATE.read_text())
    return assignments + SCRIPT.read_text().replace('\nmain "$@"\n', "\n")


@pytest.fixture(params=SHELLS)
def run(request, tmp_path):
    shell = shutil.which(request.param)
    if shell is None:
        pytest.skip(f"{request.param} is not installed")
    for name, text in STUBS.items():
        (tmp_path / name).write_text(text)
        (tmp_path / name).chmod(0o755)
    log = tmp_path / "log"

    def run_step(step, **env):
        result = subprocess.run(
            [shell, "-c", f"{functions()}\n{step}\n"],
            env={"PATH": f"{tmp_path}:/usr/bin:/bin", "STUB_LOG": str(log), **env},
            capture_output=True,
            text=True,
            timeout=30,
        )
        return result, log.read_text().splitlines()

    return run_step


@pytest.mark.parametrize("step", STEPS)
def test_a_step_passes_the_instance_id_to_aws(run, step):
    result, log = run(step)
    assert result.returncode == 0, result.stderr
    assert "--instance-id i-0123456789abcdef0" in log[-1]


@pytest.mark.parametrize("path", ["api/token", "meta-data/instance-id"])
@pytest.mark.parametrize("step", STEPS)
def test_a_failed_instance_id_read_stops_the_step(run, step, path):
    result, log = run(step, STUB_CURL_FAILS=path)
    assert result.returncode != 0
    assert [line for line in log if line.startswith("aws ")] == []


@pytest.mark.parametrize("step", STEPS)
def test_every_metadata_request_has_a_timeout(run, step):
    _, log = run(step)
    calls = [line for line in log if line.startswith("curl ")]
    assert calls
    assert [line for line in calls if "--max-time " not in line] == []


def test_a_failed_boot_ships_its_journal(run):
    result, log = run("trap ship_failed_boot EXIT; exit 3")
    assert result.returncode == 3
    assert log == ["systemctl restart journal-ship.service"]


def test_a_finished_boot_ships_nothing_more(run):
    result, log = run(
        "printf 'x\\n' >>\"$STUB_LOG\"; trap ship_failed_boot EXIT; exit 0"
    )
    assert result.returncode == 0
    assert log == ["x"]

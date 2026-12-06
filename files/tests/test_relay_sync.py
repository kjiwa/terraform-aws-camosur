import shutil
import subprocess
import sys
from pathlib import Path

import pytest

SCRIPT = Path(__file__).parent.parent / "relay-sync.sh"
SHELLS = ["sh", "dash"]
KEYS = [
    "relay/requirements.txt",
    "config/relay.json",
    "config/brain.json",
    "config/persona.toml",
]

AWS = """#!/bin/sh
printf 'aws timeout=%s %s\\n' "${STUB_TIMEOUT:-none}" "$*" >>"$STUB_LOG"
if [ "$1" = s3api ]; then
  [ "$6" != "${STUB_FAIL_KEY:-}" ] || exit 255
  printf '"etag-%s"\\n' "$6"
  exit 0
fi
for _aws_dest in "$@"; do :; done
printf 'x\\n' >"$_aws_dest"
"""

PYTHON = """#!/bin/sh
mkdir -p "$3/bin"
cp "$STUB_BIN/pip" "$3/bin/pip"
"""

PIP = """#!/bin/sh
printf 'pip timeout=%s %s\\n' "${STUB_TIMEOUT:-none}" "$*" >>"$STUB_LOG"
exit "${STUB_PIP_STATUS:-0}"
"""

TIMEOUT = """#!/bin/sh
STUB_TIMEOUT="$1"
export STUB_TIMEOUT
shift
exec "$@"
"""

SYSTEMCTL = """#!/bin/sh
printf 'systemctl %s\\n' "$*" >>"$STUB_LOG"
"""

# sha256sum and mv -T are GNU; macOS lacks them.
SHA256SUM = f"""#!{sys.executable}
import hashlib, sys
print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest() + "  -")
"""

MV = f"""#!{sys.executable}
import os, sys
assert sys.argv[1] == "-T"
os.replace(sys.argv[2], sys.argv[3])
"""

STUBS = {
    "aws": AWS,
    "python3.13": PYTHON,
    "pip": PIP,
    "timeout": TIMEOUT,
    "systemctl": SYSTEMCTL,
    "sha256sum": SHA256SUM,
    "mv": MV,
}


class Host:
    def __init__(self, tmp_path, shell):
        self.shell = shell
        self.bin = tmp_path / "bin"
        self.root = tmp_path / "relay"
        self.lock = tmp_path / "relay-sync.lock"
        self.log_file = tmp_path / "log"
        self.bin.mkdir()
        self.root.mkdir()
        for name, text in STUBS.items():
            (self.bin / name).write_text(text)
            (self.bin / name).chmod(0o755)

    def sync(self, **env):
        return subprocess.run(
            [self.shell, str(SCRIPT)],
            env={
                "PATH": f"{self.bin}:/usr/bin:/bin",
                "RELAY_BUCKET": "bucket",
                "RELAY_ROOT": str(self.root),
                "RELAY_LOCK_DIR": str(self.lock),
                "STUB_BIN": str(self.bin),
                "STUB_LOG": str(self.log_file),
                **env,
            },
            capture_output=True,
            text=True,
            timeout=30,
        )

    def log(self):
        return self.log_file.read_text().splitlines() if self.log_file.exists() else []


@pytest.fixture(params=SHELLS)
def host(request, tmp_path):
    shell = shutil.which(request.param)
    if shell is None:
        pytest.skip(f"{request.param} is not installed")
    return Host(tmp_path, shell)


def test_a_run_installs_activates_and_restarts_once(host):
    first = host.sync()
    assert first.returncode == 0, first.stderr
    release = (host.root / "state").read_text().strip()
    assert (host.root / "current").resolve() == (
        host.root / "releases" / release
    ).resolve()
    assert host.sync().returncode == 0
    restarts = [line for line in host.log() if line.startswith("systemctl")]
    assert restarts == [
        "systemctl try-restart litestream.service relay.service brain.service"
    ]


@pytest.mark.parametrize("key", KEYS)
def test_a_failed_etag_read_installs_nothing(host, key):
    result = host.sync(STUB_FAIL_KEY=key)
    assert result.returncode != 0
    assert not (host.root / "state").exists()
    assert not (host.root / "releases").exists()
    assert not [line for line in host.log() if line.startswith("systemctl")]


def test_a_run_holding_the_lock_blocks_another(host):
    host.lock.mkdir()
    result = host.sync()
    assert result.returncode != 0
    assert "relay-sync.lock" in result.stderr
    assert host.log() == []
    assert host.lock.is_dir()


@pytest.mark.parametrize("env", [{}, {"STUB_PIP_STATUS": "1"}])
def test_the_lock_is_released_when_a_run_ends(host, env):
    result = host.sync(**env)
    assert (result.returncode == 0) == (env == {})
    assert not host.lock.exists()


def test_every_network_command_has_a_timeout(host):
    assert host.sync().returncode == 0
    calls = [line for line in host.log() if line.startswith(("aws ", "pip "))]
    assert len(calls) == 9
    assert [line for line in calls if " timeout=none " in line] == []

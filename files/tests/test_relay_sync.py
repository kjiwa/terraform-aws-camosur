import fcntl
import os
import shutil
import signal
import subprocess
import sys
import time
from contextlib import contextmanager
from pathlib import Path

import pytest

SCRIPT = Path(__file__).parent.parent / "relay-sync.sh"
SHELLS = ["sh", "dash"]
PATH = "/usr/bin:/bin"
FLOCK = shutil.which("flock", path=PATH)
needs_flock = pytest.mark.skipif(FLOCK is None, reason="flock is not installed")
KEYS = [
    "relay/requirements.txt",
    "config/camosur.json",
    "config/persona.toml",
]

AWS = """#!/bin/sh
printf 'aws timeout=%s %s\\n' "${STUB_TIMEOUT:-none}" "$*" >>"$STUB_LOG"
if [ "$1" = cloudwatch ]; then
  exit "${STUB_METRIC_STATUS:-0}"
fi
if [ "$1" = s3api ]; then
  [ "$6" != "${STUB_FAIL_KEY:-}" ] || exit 255
  printf '"etag-%s%s"\\n' "$6" "${STUB_ETAG:-}"
  exit 0
fi
for _aws_dest in "$@"; do :; done
printf 'x\\n' >"$_aws_dest"
"""

PYTHON = """#!/bin/sh
mkdir -p "$3/bin"
cp "$STUB_BIN/pip" "$STUB_BIN/camosur" "$3/bin/"
"""

CAMOSUR = """#!/bin/sh
printf 'camosur %s\\n' "$*" >>"$STUB_LOG"
printf 'owner_masks: stub!*@example.com\\n'
if [ -n "${STUB_CHECK_FAILS:-}" ]; then
  printf 'error: camosur.json: unknown key\\n' >&2
  exit 1
fi
"""

PIP = """#!/bin/sh
printf 'pip timeout=%s %s\\n' "${STUB_TIMEOUT:-none}" "$*" >>"$STUB_LOG"
[ -z "${STUB_PIP_HANG:-}" ] || exec sleep 30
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
    "camosur": CAMOSUR,
    "timeout": TIMEOUT,
    "systemctl": SYSTEMCTL,
    "sha256sum": SHA256SUM,
    "mv": MV,
}


# Stands in where flock is absent; the tests that depend on locking skip there.
NO_FLOCK = """#!/bin/sh
exit 0
"""


class Host:
    def __init__(self, tmp_path, shell):
        self.shell = shell
        self.bin = tmp_path / "bin"
        self.root = tmp_path / "relay"
        self.lock = tmp_path / "relay-sync.lock"
        self.log_file = tmp_path / "log"
        self.bin.mkdir()
        self.root.mkdir()
        stubs = STUBS if FLOCK else STUBS | {"flock": NO_FLOCK}
        for name, text in stubs.items():
            (self.bin / name).write_text(text)
            (self.bin / name).chmod(0o755)

    def command(self, env):
        return {
            "args": [self.shell, str(SCRIPT)],
            "env": {
                "PATH": f"{self.bin}:{PATH}",
                "RELAY_BUCKET": "bucket",
                "METRIC_NAMESPACE": "camosur",
                "RELAY_ROOT": str(self.root),
                "RELAY_LOCK_FILE": str(self.lock),
                "STUB_BIN": str(self.bin),
                "STUB_LOG": str(self.log_file),
                **env,
            },
        }

    def sync(self, **env):
        return subprocess.run(
            **self.command(env), capture_output=True, text=True, timeout=30
        )

    @contextmanager
    def hanging_sync(self):
        """A run held inside pip; leaving the block kills its process group."""
        process = subprocess.Popen(
            **self.command({"STUB_PIP_HANG": "1"}),
            start_new_session=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        try:
            deadline = time.monotonic() + 20
            while not any(line.startswith("pip ") for line in self.log()):
                assert time.monotonic() < deadline, "the run never reached pip"
                time.sleep(0.05)
            yield
        finally:
            os.killpg(process.pid, signal.SIGKILL)
            process.wait()
            self.await_unlock()

    def await_unlock(self):
        # wait() reaps only the leader; its children hold the lock until they exit.
        deadline = time.monotonic() + 5
        with self.lock.open("a") as probe:
            while True:
                try:
                    fcntl.flock(probe, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    return
                except BlockingIOError:
                    assert time.monotonic() < deadline, "the lock was never released"
                    time.sleep(0.05)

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


@needs_flock
def test_a_run_holding_the_lock_blocks_another(host):
    with host.lock.open("w") as holder:
        fcntl.flock(holder, fcntl.LOCK_EX)
        result = host.sync()
    assert result.returncode != 0
    assert "relay-sync.lock" in result.stderr
    assert host.log() == []


@needs_flock
def test_a_killed_run_does_not_leave_the_lock_held(host):
    with host.hanging_sync():
        pass
    result = host.sync()
    assert result.returncode == 0, result.stderr


@needs_flock
@pytest.mark.parametrize("env", [{}, {"STUB_PIP_STATUS": "1"}])
def test_the_lock_is_released_when_a_run_ends(host, env):
    result = host.sync(**env)
    assert (result.returncode == 0) == (env == {})
    with host.lock.open() as probe:
        fcntl.flock(probe, fcntl.LOCK_EX | fcntl.LOCK_NB)


def test_every_network_command_has_a_timeout(host):
    assert host.sync().returncode == 0
    calls = [line for line in host.log() if line.startswith(("aws ", "pip "))]
    assert len(calls) == 7
    assert [line for line in calls if " timeout=none " in line] == []


def test_a_release_is_checked_before_it_is_activated_and_prints_nothing(host):
    result = host.sync()
    assert result.returncode == 0, result.stderr
    release = (host.root / "state").read_text().strip()
    config = host.root / "releases" / release / "camosur.json"
    assert [line for line in host.log() if line.startswith("camosur ")] == [
        f"camosur check --config {config}"
    ]
    assert "owner_masks" not in result.stdout + result.stderr


def test_a_failed_check_keeps_the_running_release(host):
    assert host.sync().returncode == 0
    running = (host.root / "state").read_text()
    current = os.readlink(host.root / "current")
    result = host.sync(STUB_CHECK_FAILS="1", STUB_ETAG="2")
    assert result.returncode != 0
    assert "unknown key" in result.stderr
    assert (host.root / "state").read_text() == running
    assert os.readlink(host.root / "current") == current
    assert len([line for line in host.log() if line.startswith("systemctl")]) == 1


def published(host):
    return [line for line in host.log() if " cloudwatch put-metric-data " in line]


def installs(host):
    return [line for line in host.log() if line.startswith("pip ")]


def test_a_rejected_release_is_not_built_again_and_still_fails(host):
    assert host.sync(STUB_CHECK_FAILS="1").returncode != 0
    again = host.sync(STUB_CHECK_FAILS="1")
    assert again.returncode != 0
    assert "rejects release" in again.stderr
    assert len(installs(host)) == 1
    assert list((host.root / "releases").iterdir()) == []


def test_changed_inputs_are_built_after_a_rejection(host):
    assert host.sync(STUB_CHECK_FAILS="1").returncode != 0
    result = host.sync(STUB_ETAG="2")
    assert result.returncode == 0, result.stderr
    assert len(installs(host)) == 2


def test_every_run_that_meets_a_rejected_release_publishes_the_metric(host):
    host.sync(STUB_CHECK_FAILS="1")
    host.sync(STUB_CHECK_FAILS="1")
    assert len(published(host)) == 2
    assert all(
        line.endswith("--namespace camosur --metric-name ReleaseRejected --value 1")
        and " timeout=none " not in line
        for line in published(host)
    )


def test_a_good_release_publishes_nothing(host):
    assert host.sync().returncode == 0
    assert published(host) == []


def test_a_failed_metric_publish_still_fails_and_is_remembered(host):
    result = host.sync(STUB_CHECK_FAILS="1", STUB_METRIC_STATUS="255")
    assert result.returncode != 0
    assert "cannot publish" in result.stderr
    assert host.sync().returncode != 0
    assert len(installs(host)) == 1


def test_a_failed_install_is_tried_again(host):
    assert host.sync(STUB_PIP_STATUS="1").returncode != 0
    result = host.sync()
    assert result.returncode == 0, result.stderr

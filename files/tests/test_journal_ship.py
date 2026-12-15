import json
import platform
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

SCRIPT = Path(__file__).parent.parent / "journal-ship.sh"
SHELLS = ["sh", "dash"]
PATH = "/usr/bin:/bin"
JQ = shutil.which("jq")
HOST = platform.node()
GROUP = "/camosur/relay"

pytestmark = pytest.mark.skipif(JQ is None, reason="jq is not installed")

# A journal of one JSON line per entry in $STUB_JOURNAL/<unit>; the cursor is
# the count of lines read. Exits 1 for a unit with no journal, as journalctl does.
JOURNALCTL = f"""#!{sys.executable}
import os, sys
from pathlib import Path
cursor = Path(next(a for a in sys.argv if a.startswith("--cursor-file=")).split("=", 1)[1])
unit = next(a for a in sys.argv if a.startswith("_SYSTEMD_UNIT=")).split("=", 1)[1]
journal = Path(os.environ["STUB_JOURNAL"]) / unit
if not journal.exists():
    sys.exit(1)
lines = journal.read_text().splitlines()
seen = int(cursor.read_text()) if cursor.exists() else 0
print("\\n".join(lines[seen:]), end="\\n" if lines[seen:] else "")
cursor.write_text(str(len(lines)))
"""

# Logs each call; a put also logs the events it was given.
AWS = f"""#!{sys.executable}
import json, os, sys
args = sys.argv[1:]
stream = args[args.index("--log-stream-name") + 1]
call = {{"call": args[1], "group": args[args.index("--log-group-name") + 1], "stream": stream}}
if args[1] == "put-log-events":
    path = args[args.index("--log-events") + 1].removeprefix("file://")
    call["events"] = json.load(open(path))
with open(os.environ["STUB_LOG"], "a") as log:
    log.write(json.dumps(call) + "\\n")
fails = args[1] == "put-log-events" and stream.endswith(os.environ.get("STUB_FAIL_STREAM", "-"))
sys.exit(255 if fails or args[1] == "create-log-stream" and os.environ.get("STUB_STREAM_EXISTS") else 0)
"""

TIMEOUT = """#!/bin/sh
shift
exec "$@"
"""


def entry(at, message):
    return json.dumps({"__REALTIME_TIMESTAMP": str(at * 1000), "MESSAGE": message})


class Host:
    def __init__(self, tmp_path, shell):
        self.shell = shell
        self.bin = tmp_path / "bin"
        self.state = tmp_path / "state"
        self.journal = tmp_path / "journal"
        self.log_file = tmp_path / "log"
        self.bin.mkdir()
        self.journal.mkdir()
        stubs = {"journalctl": JOURNALCTL, "aws": AWS, "timeout": TIMEOUT}
        for name, text in stubs.items():
            (self.bin / name).write_text(text)
            (self.bin / name).chmod(0o755)

    def log(self, unit, *entries):
        with (self.journal / f"{unit}.service").open("a") as journal:
            journal.writelines(f"{line}\n" for line in entries)

    def ship(self, **env):
        self.log_file.write_text("")
        result = subprocess.run(
            [self.shell, str(SCRIPT)],
            env={
                "PATH": f"{self.bin}:{Path(JQ).parent}:{PATH}",
                "RELAY_LOG_GROUP": GROUP,
                "JOURNAL_SHIP_STATE": str(self.state),
                "STUB_JOURNAL": str(self.journal),
                "STUB_LOG": str(self.log_file),
                **env,
            },
            capture_output=True,
            text=True,
            timeout=30,
        )
        calls = [json.loads(line) for line in self.log_file.read_text().splitlines()]
        return result, calls

    def puts(self, **env):
        result, calls = self.ship(**env)
        assert result.returncode == 0, result.stderr
        return [call for call in calls if call["call"] == "put-log-events"]


@pytest.fixture(params=SHELLS)
def host(request, tmp_path):
    shell = shutil.which(request.param)
    if shell is None:
        pytest.skip(f"{request.param} is not installed")
    return Host(tmp_path, shell)


def test_each_unit_goes_to_its_own_stream_with_its_times(host):
    host.log("relay-sync", entry(1_800_000_000_123, "relay-sync: rejected"))
    host.log("litestream", entry(1_800_000_001_000, "a"), entry(1_800_000_002_000, "b"))

    assert host.puts() == [
        {
            "call": "put-log-events",
            "group": GROUP,
            "stream": f"{HOST}/relay-sync",
            "events": [
                {"timestamp": 1_800_000_000_123, "message": "relay-sync: rejected"}
            ],
        },
        {
            "call": "put-log-events",
            "group": GROUP,
            "stream": f"{HOST}/litestream",
            "events": [
                {"timestamp": 1_800_000_001_000, "message": "a"},
                {"timestamp": 1_800_000_002_000, "message": "b"},
            ],
        },
    ]


def test_a_line_is_shipped_once(host):
    host.log("litestream", entry(1, "a"))
    host.puts()
    assert host.puts() == []
    host.log("litestream", entry(2, "b"))

    (put,) = host.puts()

    assert [event["message"] for event in put["events"]] == ["b"]


def test_the_stream_is_made_on_the_first_run_only_and_may_exist(host):
    host.log("litestream", entry(1, "a"))
    result, calls = host.ship(STUB_STREAM_EXISTS="1")
    assert result.returncode == 0, result.stderr
    assert [c["stream"] for c in calls if c["call"] == "create-log-stream"] == [
        f"{HOST}/{unit}"
        for unit in (
            "cloud-final",
            "relay-sync",
            "litestream",
            "camosur-restore",
            "relay",
            "brain",
        )
    ]
    assert [c["call"] for c in calls].count("put-log-events") == 1

    _, calls = host.ship()

    made = [c["stream"] for c in calls if c["call"] == "create-log-stream"]
    assert f"{HOST}/litestream" not in made


def test_a_failed_put_keeps_the_lines_for_the_next_run(host):
    host.log("litestream", entry(1, "a"))

    result, _ = host.ship(STUB_FAIL_STREAM="/litestream")

    assert result.returncode != 0
    (put,) = host.puts()
    assert [event["message"] for event in put["events"]] == ["a"]


def test_a_unit_that_fails_does_not_hold_back_the_others(host):
    host.log("cloud-final", entry(1, "boot"))
    host.log("relay", entry(2, "relay-secrets: cannot read /camosur/sasl/a"))

    result, calls = host.ship(STUB_FAIL_STREAM="/cloud-final")

    assert result.returncode != 0
    assert [c["stream"] for c in calls if c["call"] == "put-log-events"] == [
        f"{HOST}/cloud-final",
        f"{HOST}/relay",
    ]
    assert [put["stream"] for put in host.puts()] == [f"{HOST}/cloud-final"]


def test_lines_are_sent_in_time_order_and_a_missing_message_is_left_out(host):
    host.log(
        "relay",
        entry(5, "later"),
        entry(3, "earlier"),
        json.dumps({"__REALTIME_TIMESTAMP": "4000", "MESSAGE": None}),
    )

    (put,) = host.puts()

    assert [event["message"] for event in put["events"]] == ["earlier", "later"]


def test_a_long_backlog_is_sent_a_hundred_lines_at_a_time(host):
    host.log("cloud-final", *(entry(at, f"line {at}") for at in range(1, 251)))

    puts = host.puts()

    assert [len(put["events"]) for put in puts] == [100, 100, 50]
    assert puts[2]["events"][-1] == {"timestamp": 250, "message": "line 250"}


def test_lines_of_different_days_go_in_separate_calls(host):
    day = 86_400_000
    host.log(
        "relay-sync", entry(day - 1, "late"), entry(day, "next"), entry(day + 5, "day")
    )

    puts = host.puts()

    assert [[e["message"] for e in put["events"]] for put in puts] == [
        ["late"],
        ["next", "day"],
    ]


def test_a_message_is_cut_at_2000_characters_and_an_empty_one_is_left_out(host):
    host.log(
        "cloud-final",
        entry(1, "x" * 2500),
        entry(2, ""),
        entry(3, [104, 105]),
    )

    (put,) = host.puts()

    assert [event["message"] for event in put["events"]] == ["x" * 2000, "[104,105]"]


def test_it_refuses_to_run_without_a_log_group(host):
    host.log("litestream", entry(1, "a"))

    result, calls = host.ship(RELAY_LOG_GROUP="")

    assert result.returncode != 0
    assert calls == []

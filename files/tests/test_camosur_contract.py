"""What this module assumes about camosur, checked against the installed package.

The status plugin and the review page mirror camosur rather than import it: their zips
hold only this repository's files, and the status module packages top-level *.py alone.
"""

import base64
import json
import re
import subprocess
import sys
import sysconfig
from pathlib import Path

import plugin
import pytest
import review
import review_page
import signing
from camosur.brain import links
from camosur.brain.config import Budget
from camosur.brain.web import protocol
from camosur.runner import main, schema

ROOT = Path(__file__).parent.parent.parent
CONFIG = Path(__file__).parent / "camosur.json"
RUN = "2026-01-01T0000Z"
KEY = b"test-signing-key"
NOW = 1_800_000_000.0
HASH = "'sha256-" + "A" * 43 + "='"
BODIES = [
    b'{"check": 1, "verdict": "yes"}',
    b'{"check": 2, "verdict": "no", "extra": 1}',
    b'{"check": 0, "verdict": "yes"}',
    b'{"check": true, "verdict": "yes"}',
    b'{"check": 1, "verdict": "maybe"}',
    b"[1]",
    b"not json",
]


def setting(file: str, name: str) -> str:
    """The right-hand side of an assignment in a .tf file."""
    return re.search(rf"^\s*{name}\s*=\s*(.+)$", (ROOT / file).read_text(), re.M)[1]


def check(path: Path):
    """stdout is discarded: the report names the owner masks."""
    return subprocess.run(
        [sys.executable, "-m", "camosur.runner.main", "check", "--config", str(path)],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
        cwd=path.parent,
        timeout=60,
    )


def test_the_rendered_config_passes_camosur_check():
    result = check(CONFIG)
    assert result.returncode == 0, result.stderr


def test_the_example_persona_loads_with_it(tmp_path):
    persona = ROOT / "examples" / "minimal" / "persona.example.toml"
    config = tmp_path / "camosur.json"
    config.write_text(CONFIG.read_text())
    (tmp_path / "persona.toml").write_text(persona.read_text())
    result = check(config)
    assert result.returncode == 0, result.stderr


def test_the_check_rejects_a_key_camosur_does_not_know(tmp_path):
    config = tmp_path / "camosur.json"
    config.write_text(json.dumps({**json.loads(CONFIG.read_text()), "nicks": []}))
    assert check(config).returncode != 0


def test_every_module_owned_key_is_a_camosur_key():
    owned = json.loads(setting("locals.tf", "module_keys"))
    assert set(owned) <= set(schema.TOP) | set(schema.SECTIONS)


@pytest.mark.parametrize("side", ["relay", "brain"])
def test_the_units_command_parses(side):
    unit = (ROOT / "files" / "camosur.service.tftpl").read_text()
    command = re.search(r"^ExecStart=\S+ (.+)$", unit, re.M)[1]
    argv = command.replace("${side}", side).replace("${db_path}", "camosur.db").split()
    assert main.parse(argv).only == side


def test_the_review_job_runs_a_command_camosur_has(monkeypatch):
    commands = []
    monkeypatch.setattr(
        review, "PACKAGES", str(Path(sysconfig.get_path("scripts")).parent)
    )
    with monkeypatch.context() as patched:
        patched.setattr(
            review.subprocess, "run", lambda argv, **_: commands.append(argv)
        )
        review.review("data")
    argv = commands[0]
    head = argv[: argv.index("review") + 1]
    result = subprocess.run(
        [*head, "--help"], capture_output=True, text=True, timeout=60
    )
    assert result.returncode == 0, result.stderr


def test_the_alarm_defaults_are_camosur_budget_defaults():
    for name in ("usd_per_day", "soft_ratio"):
        expression = setting("locals.tf", name)
        assert float(re.search(r", ([0-9.]+)\)$", expression)[1]) == getattr(
            Budget(), name
        )


@pytest.mark.parametrize("scope", ["", links.review_scope(RUN)])
def test_the_lambdas_accept_exactly_the_tokens_camosur_issues(scope):
    token = links.issue(KEY, NOW, 60, scope)
    assert signing.valid(KEY, token, NOW, scope)
    assert not signing.valid(KEY, token, NOW + 60, scope)
    assert not signing.valid(KEY, token, NOW, links.review_scope("2026-01-02T0000Z"))


def test_the_status_plugin_reads_what_camosur_publishes():
    assert setting("status.tf", "status_object") == f'"{protocol.STATUS_OBJECT}"'
    assert plugin.SECTIONS == protocol.SECTIONS
    published = {"spend": {"title": "Spend", "rows": []}, "release": None}
    assert {
        name: plugin._section(published, name) for name in plugin.SECTIONS
    } == protocol.published_sections(published)


def test_the_review_page_routes_and_limits_match():
    assert review_page.PATH.pattern == protocol.REVIEW_PATH.pattern
    assert review_page.ANSWER_PATH.pattern == protocol.ANSWER_PATH.pattern
    assert review_page.MAX_ANSWER_BYTES == protocol.MAX_ANSWER_BYTES
    assert review_page.EXPIRED == protocol.REVIEW_EXPIRED


@pytest.mark.parametrize("hashes", ["", HASH, f"{HASH} {HASH}", "'unsafe-inline'"])
def test_the_review_page_headers_match(hashes):
    served = review_page._response(
        200, "text/html", "", review_page._scripts({"script-hashes": hashes})
    )["headers"]
    expected = protocol.private_headers(hashes)
    for name in ("Cache-Control", "Referrer-Policy", "Content-Security-Policy"):
        assert served[name] == expected[name]


class FakeS3:
    def __init__(self):
        self.calls = []

    def put_object(self, **kwargs):
        self.calls.append((kwargs["Key"], kwargs["Body"]))

    def get_object(self, **kwargs):
        self.calls.append(kwargs["Key"])
        return {"ContentLength": 10_000_000}


@pytest.fixture
def s3(monkeypatch):
    fake = FakeS3()
    monkeypatch.setenv("DATA_BUCKET", "data")
    monkeypatch.setattr(review_page.boto3, "client", lambda service: fake)
    monkeypatch.setattr(review_page, "_denied", lambda event, run: None)
    return fake


def test_the_review_page_reads_the_report_camosur_publishes(s3):
    review_page._report(RUN, "GET")
    assert s3.calls == [protocol.report_key(RUN)]


@pytest.mark.parametrize("body", BODIES)
def test_the_review_page_stores_the_answer_camosur_imports(s3, body):
    event = {"body": base64.b64encode(body).decode(), "isBase64Encoded": True}
    status = review_page._answer(event, RUN)["statusCode"]
    expected = protocol.answer_object(body, RUN)
    assert status == (204 if expected else 400)
    assert s3.calls == ([expected] if expected else [])

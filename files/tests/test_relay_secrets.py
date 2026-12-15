import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPT = Path(__file__).parent.parent / "relay-secrets.sh"
SHELLS = ["sh", "dash"]
PASSWORD = "p @ss'w\"ord$HOME*"

AWS = """#!/bin/sh
printf 'aws timeout=%s %s\\n' "${STUB_TIMEOUT:-none}" "$*" >>"$STUB_LOG"
[ "$4" != "${STUB_FAIL_PARAMETER:-}" ] || exit 254
[ "$4" != /camosur/sasl/odd ] || { printf '%s\\n' "$STUB_PASSWORD"; exit 0; }
printf 'secret-of-%s\\n' "$4"
"""

TIMEOUT = """#!/bin/sh
STUB_TIMEOUT="$1"
export STUB_TIMEOUT
shift
exec "$@"
"""

PRINT = 'printf "%s|%s" "${A_PW:-unset}" "${B_PW:-unset}"'


@pytest.fixture(params=SHELLS)
def run(request, tmp_path):
    shell = shutil.which(request.param)
    if shell is None:
        pytest.skip(f"{request.param} is not installed")
    for name, text in {"aws": AWS, "timeout": TIMEOUT}.items():
        (tmp_path / name).write_text(text)
        (tmp_path / name).chmod(0o755)
    log = tmp_path / "log"
    log.touch()

    def run_wrapped(command=PRINT, **env):
        result = subprocess.run(
            [shell, str(SCRIPT), "sh", "-c", command],
            env={
                "PATH": f"{tmp_path}:/usr/bin:/bin",
                "STUB_LOG": str(log),
                "STUB_PASSWORD": PASSWORD,
                **env,
            },
            capture_output=True,
            text=True,
            timeout=30,
        )
        return result, log.read_text().splitlines()

    return run_wrapped


def test_each_password_reaches_the_command_in_its_variable(run):
    result, log = run(RELAY_SASL_PARAMETERS="A_PW=/camosur/sasl/a B_PW=/camosur/sasl/b")

    assert result.returncode == 0, result.stderr
    assert result.stdout == "secret-of-/camosur/sasl/a|secret-of-/camosur/sasl/b"
    assert log == [
        f"aws timeout=30 ssm get-parameter --name /camosur/sasl/{name} "
        "--with-decryption --query Parameter.Value --output text"
        for name in ("a", "b")
    ]


def test_a_password_is_passed_as_stored(run):
    result, _ = run(RELAY_SASL_PARAMETERS="A_PW=/camosur/sasl/odd")

    assert result.stdout == f"{PASSWORD}|unset"


def test_an_unreadable_parameter_is_named_and_the_command_does_not_run(run):
    result, _ = run(
        RELAY_SASL_PARAMETERS="A_PW=/camosur/sasl/a B_PW=/camosur/sasl/b",
        STUB_FAIL_PARAMETER="/camosur/sasl/b",
    )

    assert result.returncode == 1
    assert result.stdout == ""
    assert "relay-secrets: cannot read /camosur/sasl/b" in result.stderr


def test_it_refuses_to_run_without_parameters(run):
    result, log = run()

    assert result.returncode != 0
    assert result.stdout == ""
    assert log == []

import os
import subprocess

import pytest
import review


@pytest.fixture
def calls(monkeypatch, tmp_path):
    recorded = []

    def run(command, **kwargs):
        recorded.append((command, kwargs))
        return subprocess.CompletedProcess(command, 0)

    class Client:
        def download_file(self, bucket, key, path):
            recorded.append((("download", bucket, key), {}))

    monkeypatch.setattr(review.subprocess, "run", run)
    monkeypatch.setattr(review.boto3, "client", lambda service: Client())
    monkeypatch.setattr(review, "DATABASE", str(tmp_path / "camosur.db"))
    monkeypatch.setattr(review, "CONFIG", str(tmp_path / "camosur.toml"))
    monkeypatch.setenv("DATA_BUCKET", "data")
    monkeypatch.setenv("RELAY_BUCKET", "relay")
    return recorded


def test_runs_the_locked_install_the_restore_and_the_review_in_order(calls):
    review.handler({}, None)

    assert calls[0][0] == ("download", "relay", "relay/requirements.txt")
    assert "--require-hashes" in calls[1][0]
    assert calls[2][0][1:3] == ["restore", "-o"]
    assert calls[2][0][-1] == "s3://data/camosur.db"
    assert calls[3][0][-2:] == ["--out", "s3://data/review"]


def test_the_judge_config_is_passed_only_when_it_ships(calls, tmp_path):
    review.handler({}, None)
    assert "--config" not in calls[-1][0]

    (tmp_path / "camosur.toml").write_text("")
    review.handler({}, None)
    assert calls[-1][0][-2:] == ["--config", str(tmp_path / "camosur.toml")]


def test_a_failed_step_fails_the_invocation(monkeypatch, calls):
    def fail(command, **kwargs):
        raise subprocess.CalledProcessError(1, command)

    monkeypatch.setattr(review.subprocess, "run", fail)

    with pytest.raises(subprocess.CalledProcessError):
        review.handler({}, None)


def test_a_stale_database_is_removed_before_the_restore(calls, tmp_path):
    stale = tmp_path / "camosur.db"
    stale.write_text("old")

    review.restore("data")

    assert not os.path.exists(stale)

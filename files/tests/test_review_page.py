import hmac
import time

import boto3
import pytest
import review_page
import signing
from moto import mock_aws

BUCKET = "camosur-data-test"
KEY = b"test-signing-key"
RUN = "2026-01-01T0000Z"
NOW = 1_800_000_000.0
HTML = b"<html><body>report</body></html>"


def token(scope, ttl=3600, key=KEY):
    expiry = str(int(NOW) + ttl)
    message = f"{scope}\n{expiry}" if scope else expiry
    return f"{expiry}.{hmac.new(key, message.encode(), 'sha256').hexdigest()}"


def request(run=RUN, t=None, method="GET", path=None):
    query = {} if t is None else {"t": t}
    return {
        "rawPath": path or f"/review/{run}",
        "rawQueryString": "" if t is None else f"t={t}",
        "queryStringParameters": query or None,
        "requestContext": {"http": {"method": method}},
    }


@pytest.fixture(autouse=True)
def aws(monkeypatch):
    for name, value in {
        "AWS_ACCESS_KEY_ID": "test",
        "AWS_SECRET_ACCESS_KEY": "test",
        "AWS_DEFAULT_REGION": "us-west-2",
        "STATUS_KEY_PARAMETER": "/camosur/status-key",
        "DATA_BUCKET": BUCKET,
    }.items():
        monkeypatch.setenv(name, value)
    monkeypatch.setattr(signing, "_key", None)
    monkeypatch.setattr(signing, "_key_loaded_at", 0.0)
    monkeypatch.setattr(time, "time", lambda: NOW)
    with mock_aws():
        boto3.client("s3").create_bucket(
            Bucket=BUCKET, CreateBucketConfiguration={"LocationConstraint": "us-west-2"}
        )
        boto3.client("s3").put_object(
            Bucket=BUCKET, Key=f"review/{RUN}/report.html", Body=HTML
        )
        boto3.client("ssm").put_parameter(
            Name="/camosur/status-key", Value=KEY.decode() + "\n", Type="SecureString"
        )
        yield


def test_a_valid_token_returns_the_report():
    response = review_page.handler(request(t=token(f"review/{RUN}")), None)

    assert response["statusCode"] == 200
    assert response["body"] == HTML.decode()
    assert response["headers"]["Content-Type"] == "text/html; charset=utf-8"


def test_every_response_is_uncacheable_and_locked_down():
    for event in (request(t=token(f"review/{RUN}")), request(), request(run="x")):
        headers = review_page.handler(event, None)["headers"]
        assert headers["Cache-Control"] == "no-store"
        assert headers["Referrer-Policy"] == "no-referrer"
        assert (
            headers["Content-Security-Policy"]
            == "default-src 'none'; style-src 'unsafe-inline'; img-src data:"
        )


@pytest.mark.parametrize(
    "t",
    [
        None,
        "",
        "garbage",
        token(f"review/{RUN}")[:-1] + "0",
        token(f"review/{RUN}", ttl=-1),
        token(""),
        token("review/2026-01-02T0000Z"),
        token(f"review/{RUN}", key=b"other"),
    ],
    ids=[
        "missing",
        "empty",
        "garbage",
        "tampered",
        "expired",
        "status-token",
        "other-run",
        "wrong-key",
    ],
)
def test_a_bad_token_is_forbidden(t):
    response = review_page.handler(request(t=t), None)

    assert response["statusCode"] == 403
    assert "Message the bot with: review" in response["body"]
    assert "report" not in response["body"]


@pytest.mark.parametrize(
    "path",
    [
        "/review/../status",
        "/review/2026-01-01T0000Z/extra",
        "/review/2026-01-01",
        "/review/",
        "/status",
    ],
)
def test_a_bad_path_is_not_found(path):
    response = review_page.handler(request(t=token(f"review/{RUN}"), path=path), None)

    assert response["statusCode"] == 404


def test_only_get_is_served():
    response = review_page.handler(
        request(t=token(f"review/{RUN}"), method="POST"), None
    )

    assert response["statusCode"] == 405


def test_a_missing_run_is_not_found():
    run = "2026-01-02T0000Z"
    response = review_page.handler(request(run=run, t=token(f"review/{run}")), None)

    assert response["statusCode"] == 404


def test_an_unreadable_key_is_unavailable_not_forbidden(monkeypatch):
    monkeypatch.setenv("STATUS_KEY_PARAMETER", "/missing")

    response = review_page.handler(request(t=token(f"review/{RUN}")), None)

    assert response["statusCode"] == 503
    assert "expired" not in response["body"]


def test_head_returns_the_headers_without_a_body():
    response = review_page.handler(
        request(t=token(f"review/{RUN}"), method="HEAD"), None
    )

    assert response["statusCode"] == 200
    assert response["body"] == ""
    assert response["headers"]["Content-Type"] == "text/html; charset=utf-8"


def test_head_with_a_bad_token_is_forbidden():
    response = review_page.handler(request(t="1.2", method="HEAD"), None)

    assert response["statusCode"] == 403


def test_a_report_over_the_response_limit_is_refused(monkeypatch):
    monkeypatch.setattr(review_page, "MAX_REPORT_BYTES", len(HTML) - 1)

    response = review_page.handler(request(t=token(f"review/{RUN}")), None)

    assert response["statusCode"] == 413


def test_the_query_string_is_never_logged(caplog):
    caplog.set_level("DEBUG")
    secret = token(f"review/{RUN}")

    review_page.handler(request(t=secret), None)
    review_page.handler(request(t=secret[:-1] + "0"), None)

    assert secret[:20] not in caplog.text

import base64
import hashlib
import hmac
import json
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


def request(run=RUN, t=None, method="GET", path=None, body=None, encoded=False):
    query = {} if t is None else {"t": t}
    event = {
        "rawPath": path or f"/review/{run}",
        "rawQueryString": "" if t is None else f"t={t}",
        "queryStringParameters": query or None,
        "requestContext": {"http": {"method": method}},
    }
    if body is not None:
        event["body"] = base64.b64encode(body).decode() if encoded else body.decode()
        event["isBase64Encoded"] = encoded
    return event


def answer(body, run=RUN, t=..., **extra):
    t = token(f"review/{run}") if t is ... else t
    return request(
        run=run, t=t, method="POST", path=f"/review/{run}/answer", body=body, **extra
    )


def stored():
    s3 = boto3.client("s3")
    listed = s3.list_objects_v2(Bucket=BUCKET, Prefix="review/answers/")
    return {
        o["Key"]: json.loads(s3.get_object(Bucket=BUCKET, Key=o["Key"])["Body"].read())
        for o in listed.get("Contents", [])
    }


SCRIPT_HASH = "'sha256-" + "A" * 43 + "='"
BASE_CSP = "default-src 'none'; style-src 'unsafe-inline'; img-src data:"


def put_hashes(value):
    boto3.client("s3").put_object(
        Bucket=BUCKET,
        Key=f"review/{RUN}/report.html",
        Body=HTML,
        Metadata={} if value is None else {"script-hashes": value},
    )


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


def test_only_get_head_and_post_are_served():
    response = review_page.handler(
        request(t=token(f"review/{RUN}"), method="PUT"), None
    )

    assert response["statusCode"] == 405


def test_a_post_to_the_report_path_is_not_found():
    response = review_page.handler(
        request(t=token(f"review/{RUN}"), method="POST"), None
    )

    assert response["statusCode"] == 404


def test_a_get_to_the_answer_path_is_not_found():
    event = answer(b"")
    event["requestContext"]["http"]["method"] = "GET"

    assert review_page.handler(event, None)["statusCode"] == 404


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


def test_a_valid_answer_is_stored_and_acknowledged():
    response = review_page.handler(answer(b'{"check": 3, "verdict": "no"}'), None)

    assert response["statusCode"] == 204
    assert response["body"] == ""
    ((key, body),) = stored().items()
    assert key == "review/answers/3.json"
    assert body == {"check": 3, "verdict": "no", "run": RUN}


def test_a_base64_body_is_decoded():
    response = review_page.handler(
        answer(b'{"check": 1, "verdict": "yes"}', encoded=True), None
    )

    assert response["statusCode"] == 204
    assert list(stored().values()) == [{"check": 1, "verdict": "yes", "run": RUN}]


def test_the_same_check_answered_twice_keeps_the_last_answer_in_one_object():
    for verdict in ("no", "yes"):
        body = json.dumps({"check": 2, "verdict": verdict}).encode()
        review_page.handler(answer(body), None)

    assert stored() == {
        "review/answers/2.json": {"check": 2, "verdict": "yes", "run": RUN}
    }


def test_an_unwritable_bucket_is_unavailable(monkeypatch):
    monkeypatch.setenv("DATA_BUCKET", "missing-bucket")

    response = review_page.handler(answer(b'{"check": 1, "verdict": "yes"}'), None)

    assert response["statusCode"] == 503
    assert "Try the answer again" in response["body"]


def test_an_answer_response_is_uncacheable_and_locked_down():
    headers = review_page.handler(answer(b'{"check": 1, "verdict": "yes"}'), None)[
        "headers"
    ]

    assert headers["Cache-Control"] == "no-store"
    assert headers["Content-Security-Policy"] == BASE_CSP


@pytest.mark.parametrize(
    "t",
    [None, "garbage", token(f"review/{RUN}", ttl=-1), token(""), token("review/x")],
)
def test_an_answer_with_a_bad_token_is_forbidden_and_stores_nothing(t):
    response = review_page.handler(answer(b'{"check": 1, "verdict": "yes"}', t=t), None)

    assert response["statusCode"] == 403
    assert stored() == {}


@pytest.mark.parametrize(
    "body",
    [
        b"",
        b"not json",
        b"[]",
        b'"yes"',
        b"{}",
        b'{"check": 1}',
        b'{"verdict": "yes"}',
        b'{"check": 1, "verdict": "maybe"}',
        b'{"check": 1, "verdict": "YES"}',
        b'{"check": 0, "verdict": "yes"}',
        b'{"check": -1, "verdict": "yes"}',
        b'{"check": "1", "verdict": "yes"}',
        b'{"check": 1.5, "verdict": "yes"}',
        b'{"check": true, "verdict": "yes"}',
    ],
)
def test_a_bad_answer_body_is_rejected_and_stores_nothing(body):
    response = review_page.handler(answer(body), None)

    assert response["statusCode"] == 400
    assert stored() == {}


def test_a_body_that_is_not_utf8_or_base64_is_rejected():
    assert (
        review_page.handler(answer(b"\xff\xfe", encoded=True), None)["statusCode"]
        == 400
    )
    event = answer(b"")
    event["body"], event["isBase64Encoded"] = "!!!", True
    assert review_page.handler(event, None)["statusCode"] == 400
    assert stored() == {}


def test_a_missing_body_is_rejected():
    event = answer(b"")
    del event["body"]

    assert review_page.handler(event, None)["statusCode"] == 400


def test_an_oversized_answer_is_refused_before_it_is_parsed():
    body = b'{"check": 1, "verdict": "yes", "pad": "' + b"x" * 256 + b'"}'

    response = review_page.handler(answer(body), None)

    assert response["statusCode"] == 413
    assert stored() == {}


def test_an_answer_at_the_size_limit_is_accepted():
    body = b'{"check": 1, "verdict": "yes"}'
    body += b" " * (256 - len(body))

    assert review_page.handler(answer(body), None)["statusCode"] == 204


def test_the_body_hash_header_is_left_to_the_function_url_signature():
    event = answer(b'{"check": 1, "verdict": "yes"}')
    event["headers"] = {"x-amz-content-sha256": hashlib.sha256(b"other").hexdigest()}

    assert review_page.handler(event, None)["statusCode"] == 204


def test_an_answer_for_another_run_needs_that_runs_token():
    response = review_page.handler(
        answer(
            b'{"check": 1, "verdict": "yes"}',
            run="2026-01-02T0000Z",
            t=token(f"review/{RUN}"),
        ),
        None,
    )

    assert response["statusCode"] == 403


def test_the_answer_query_string_is_never_logged(caplog):
    caplog.set_level("DEBUG")
    secret = token(f"review/{RUN}")

    review_page.handler(answer(b'{"check": 1, "verdict": "yes"}', t=secret), None)
    review_page.handler(answer(b"bad", t=secret), None)

    assert secret[:20] not in caplog.text


@pytest.mark.parametrize(
    "hashes",
    [SCRIPT_HASH, f"{SCRIPT_HASH} 'sha256-{'b' * 42}+='"],
    ids=["one", "two"],
)
def test_script_hashes_in_the_metadata_extend_the_csp(hashes):
    put_hashes(hashes)

    headers = review_page.handler(request(t=token(f"review/{RUN}")), None)["headers"]

    assert headers["Content-Security-Policy"] == (
        f"{BASE_CSP}; script-src {hashes}; connect-src 'self'"
    )


@pytest.mark.parametrize(
    "hashes",
    [
        None,
        "",
        " ",
        "'unsafe-inline'",
        "'sha256-short='",
        SCRIPT_HASH + ";",
        SCRIPT_HASH + " 'unsafe-eval'",
        "sha256-" + "A" * 43 + "=",
        SCRIPT_HASH + "  " + SCRIPT_HASH,
        "'sha256-" + "A" * 44 + "='",
        "*",
    ],
)
def test_missing_or_malformed_metadata_leaves_the_csp_alone(hashes):
    put_hashes(hashes)

    headers = review_page.handler(request(t=token(f"review/{RUN}")), None)["headers"]

    assert headers["Content-Security-Policy"] == BASE_CSP


def test_head_carries_the_hashed_csp_too():
    put_hashes(SCRIPT_HASH)

    headers = review_page.handler(
        request(t=token(f"review/{RUN}"), method="HEAD"), None
    )["headers"]

    assert "script-src" in headers["Content-Security-Policy"]


def test_only_the_report_gets_the_script_source():
    put_hashes(SCRIPT_HASH)

    forbidden = review_page.handler(request(t=None), None)["headers"]

    assert forbidden["Content-Security-Policy"] == BASE_CSP

"""Serves one review run's report.html and takes the owner's answers, behind a run-scoped signed link.

A Lambda function URL behind CloudFront OAC. The link is
/review/<run>?t=<expiry>.<signature>, signed by the brain with the status key
and scope "review/<run>". The page posts {check, verdict} to
/review/<run>/answer with the same query string; the brain reads the object
left under review/answers/. Nothing here logs the query string: it holds the token.
"""

import base64
import binascii
import json
import os
import re
import time

import boto3
import signing
from botocore.exceptions import BotoCoreError, ClientError

RUN = r"(\d{4}-\d{2}-\d{2}T\d{4}Z)"
PATH = re.compile(rf"/review/{RUN}")
ANSWER_PATH = re.compile(rf"/review/{RUN}/answer")

# The report's own scripts, as CSP hash sources; anything else in the metadata is ignored.
SCRIPT_HASHES = re.compile(
    r"'sha256-[A-Za-z0-9+/]{43}='( 'sha256-[A-Za-z0-9+/]{43}=')*"
)
VERDICTS = ("yes", "no")

HEADERS = {
    "Cache-Control": "no-store",
    "Referrer-Policy": "no-referrer",
    "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; img-src data:",
}

EXPIRED = "This link is not valid or has expired. Message the bot with: review"

MAX_ANSWER_BYTES = 256

# A Lambda function URL response is capped at 6 MB; the rest is headroom.
MAX_REPORT_BYTES = 5_000_000


def handler(event, context):
    method = event["requestContext"]["http"]["method"]
    path = event.get("rawPath", "")
    if method == "POST":
        match = ANSWER_PATH.fullmatch(path)
        return _text(404, "Not found") if match is None else _answer(event, match[1])
    if method not in ("GET", "HEAD"):
        return _text(405, "Method not allowed")
    match = PATH.fullmatch(path)
    if match is None:
        return _text(404, "Not found")
    return _denied(event, match[1]) or _report(match[1], method)


def _denied(event, run: str) -> dict | None:
    """The refusal for a link that does not open `run`, or None when it does."""
    try:
        key = signing.load_key(os.environ["STATUS_KEY_PARAMETER"])
    except (BotoCoreError, ClientError):
        return _text(503, "Temporarily unavailable. Try the link again in a minute.")
    token = (event.get("queryStringParameters") or {}).get("t", "")
    if not signing.valid(key, token, time.time(), f"review/{run}"):
        return _text(403, EXPIRED)
    return None


def _report(run: str, method: str) -> dict:
    try:
        report = boto3.client("s3").get_object(
            Bucket=os.environ["DATA_BUCKET"], Key=f"review/{run}/report.html"
        )
    except ClientError as error:
        if error.response["Error"]["Code"] == "NoSuchKey":
            return _text(404, "Not found")
        raise
    if report["ContentLength"] > MAX_REPORT_BYTES:
        return _text(413, "This report is too large to serve.")
    body = "" if method == "HEAD" else report["Body"].read().decode()
    return _response(
        200, "text/html; charset=utf-8", body, _scripts(report.get("Metadata", {}))
    )


def _scripts(metadata: dict) -> str:
    """The CSP clause that lets the report's hashed scripts run and post back, or ''."""
    hashes = metadata.get("script-hashes", "")
    if SCRIPT_HASHES.fullmatch(hashes) is None:
        return ""
    return f"; script-src {hashes}; connect-src 'self'"


def _answer(event, run: str) -> dict:
    refusal = _denied(event, run)
    if refusal:
        return refusal
    body = _body(event)
    if body is None:
        return _text(400, "Bad request")
    if len(body) > MAX_ANSWER_BYTES:
        return _text(413, "Too large")
    answer = _parse(body)
    if answer is None:
        return _text(400, "Bad request")
    try:
        boto3.client("s3").put_object(
            Bucket=os.environ["DATA_BUCKET"],
            Key=f"review/answers/{answer['check']}.json",
            Body=json.dumps({**answer, "run": run}).encode(),
            ContentType="application/json",
        )
    except (BotoCoreError, ClientError):
        return _text(503, "Temporarily unavailable. Try the answer again in a minute.")
    return _response(204, "text/plain; charset=utf-8", "")


def _body(event) -> bytes | None:
    raw = event.get("body")
    if raw is None:
        return None
    if not event.get("isBase64Encoded"):
        return raw.encode()
    try:
        return base64.b64decode(raw, validate=True)
    except binascii.Error:
        return None


def _parse(body: bytes) -> dict | None:
    """{check, verdict} when the body is exactly that shape, else None."""
    try:
        parsed = json.loads(body)
    except ValueError:
        return None
    if not isinstance(parsed, dict):
        return None
    check, verdict = parsed.get("check"), parsed.get("verdict")
    if type(check) is not int or check < 1 or verdict not in VERDICTS:
        return None
    return {"check": check, "verdict": verdict}


def _text(status: int, body: str) -> dict:
    return _response(status, "text/plain; charset=utf-8", body)


def _response(status: int, content_type: str, body: str, csp_extra: str = "") -> dict:
    csp = HEADERS["Content-Security-Policy"] + csp_extra
    return {
        "statusCode": status,
        "headers": {
            **HEADERS,
            "Content-Security-Policy": csp,
            "Content-Type": content_type,
        },
        "body": body,
    }

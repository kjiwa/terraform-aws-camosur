"""Serves one review run's report.html behind a run-scoped signed link.

A Lambda function URL behind CloudFront OAC. The link is
/review/<run>?t=<expiry>.<signature>, signed by the brain with the status key
and scope "review/<run>". Nothing here logs the query string: it holds the token.
"""

import os
import re
import time

import boto3
import signing
from botocore.exceptions import BotoCoreError, ClientError

PATH = re.compile(r"/review/(\d{4}-\d{2}-\d{2}T\d{4}Z)")

HEADERS = {
    "Cache-Control": "no-store",
    "Referrer-Policy": "no-referrer",
    "Content-Security-Policy": "default-src 'none'; style-src 'unsafe-inline'; img-src data:",
}

EXPIRED = "This link is not valid or has expired. Message the bot with: review"


def handler(event, context):
    if event["requestContext"]["http"]["method"] != "GET":
        return _text(405, "Method not allowed")
    match = PATH.fullmatch(event.get("rawPath", ""))
    if match is None:
        return _text(404, "Not found")
    run = match.group(1)
    if not _authorized(event, f"review/{run}"):
        return _text(403, EXPIRED)
    try:
        report = boto3.client("s3").get_object(
            Bucket=os.environ["DATA_BUCKET"], Key=f"review/{run}/report.html"
        )["Body"]
    except ClientError as error:
        if error.response["Error"]["Code"] == "NoSuchKey":
            return _text(404, "Not found")
        raise
    return _response(200, "text/html; charset=utf-8", report.read().decode())


def _authorized(event, scope: str) -> bool:
    token = (event.get("queryStringParameters") or {}).get("t", "")
    try:
        key = signing.load_key(os.environ["STATUS_KEY_PARAMETER"])
    except (BotoCoreError, ClientError):
        return False
    return signing.valid(key, token, time.time(), scope)


def _text(status: int, body: str) -> dict:
    return _response(status, "text/plain; charset=utf-8", body)


def _response(status: int, content_type: str, body: str) -> dict:
    return {
        "statusCode": status,
        "headers": {**HEADERS, "Content-Type": content_type},
        "body": body,
    }

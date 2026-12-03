"""Status-page plugin: the sign-in gate and the sections the brain published.

The status Lambda imports this module as `plugin`, with `signing` beside it at
the zip root. The brain writes the sections to S3 (`brain/statuspage.py`); this
module only reads them, so it needs no table and no brain code.
"""

import json
import os
import time
from functools import partial

import boto3
import signing
from botocore.exceptions import BotoCoreError, ClientError

SECTIONS = ("presence", "release", "spend", "channels", "activity")

KEY_TTL_SECONDS = 600

_key = None
_key_loaded_at = 0.0


def load_key() -> bytes:
    global _key, _key_loaded_at
    now = time.time()
    if _key is None or now - _key_loaded_at >= KEY_TTL_SECONDS:
        response = boto3.client("ssm").get_parameter(
            Name=os.environ["STATUS_KEY_PARAMETER"], WithDecryption=True
        )
        _key = response["Parameter"]["Value"].strip().encode()
        _key_loaded_at = now
    return _key


def authenticate(headers: dict) -> str | None:
    token = headers.get("x-camosur-token", "")
    if not token:
        return None
    try:
        key = load_key()
    except (BotoCoreError, ClientError):
        return None
    return "viewer" if signing.valid(key, token, time.time()) else None


def _read() -> dict:
    body = boto3.client("s3").get_object(
        Bucket=os.environ["STATUS_BUCKET"], Key=os.environ["STATUS_OBJECT"]
    )["Body"]
    return json.loads(body.read())["sections"]


def _unavailable(name: str) -> dict:
    return {
        "title": name.title(),
        "rows": [
            {
                "label": "Status",
                "value": "unavailable",
                "caption": "The brain has not published this section, or it cannot be read",
            }
        ],
    }


def _section(published: dict, name: str) -> dict:
    return published.get(name) or _unavailable(name)


def sections() -> dict:
    """One S3 read per request; the collectors then run in threads over its result."""
    try:
        published = _read()
    except (BotoCoreError, ClientError, ValueError, KeyError, AttributeError):
        published = {}
    return {name: partial(_section, published, name) for name in SECTIONS}

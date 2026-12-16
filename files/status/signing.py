"""Signed-link token: "<expiry>.<hex HMAC-SHA256>".

The HMAC message is "<scope>\\n<expiry>" for a scoped token and "<expiry>"
alone for the unscoped status token, so a status token never opens a scope.
The key is the SSM SecureString shared by the status page and the review page.
Mirrors camosur's camosur.brain.links: neither Lambda installs camosur, and
files/tests/test_camosur_contract.py holds the two together.
"""

import hmac
import time

import boto3

KEY_TTL_SECONDS = 600

_key = None
_key_loaded_at = 0.0


def load_key(parameter: str) -> bytes:
    global _key, _key_loaded_at
    now = time.time()
    if _key is None or now - _key_loaded_at >= KEY_TTL_SECONDS:
        response = boto3.client("ssm").get_parameter(
            Name=parameter, WithDecryption=True
        )
        _key = response["Parameter"]["Value"].strip().encode()
        _key_loaded_at = now
    return _key


def valid(key: bytes, token: str, now: float, scope: str = "") -> bool:
    expiry, _, signature = token.partition(".")
    # isascii first: str.isdigit() is true for characters int() rejects, and
    # compare_digest raises on a non-ASCII str.
    if not (expiry.isascii() and expiry.isdigit() and signature.isascii()):
        return False
    return (
        hmac.compare_digest(signature, _sign(key, expiry, scope)) and int(expiry) > now
    )


def _sign(key: bytes, expiry: str, scope: str) -> str:
    message = f"{scope}\n{expiry}" if scope else expiry
    return hmac.new(key, message.encode(), "sha256").hexdigest()

"""Status-page sign-in token: "<expiry>.<hex HMAC-SHA256 of the expiry>"."""

import hmac


def valid(key: bytes, token: str, now: float) -> bool:
    expiry, _, signature = token.partition(".")
    # isascii first: str.isdigit() is true for characters int() rejects, and
    # compare_digest raises on a non-ASCII str.
    if not (expiry.isascii() and expiry.isdigit() and signature.isascii()):
        return False
    return hmac.compare_digest(signature, _sign(key, expiry)) and int(expiry) > now


def _sign(key: bytes, expiry: str) -> str:
    return hmac.new(key, expiry.encode(), "sha256").hexdigest()

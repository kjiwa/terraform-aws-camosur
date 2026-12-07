import hmac

import signing

SCOPE = "review/2026-01-01T0000Z"
EXPIRY = "1800000060"

# Shared with camosur's brain/links.py tests: both sides must produce it.
VECTOR_KEY = b"test-signing-key"
VECTOR_SIGNATURE = "461b68b76eeefef90a04a609093a6905e7ac8288a01e25661b9a4819721ef8cb"


def scoped(key, scope, expiry):
    return (
        f"{expiry}.{hmac.new(key, f'{scope}\n{expiry}'.encode(), 'sha256').hexdigest()}"
    )


def test_the_scoped_test_vector(now):
    token = f"{EXPIRY}.{VECTOR_SIGNATURE}"
    assert scoped(VECTOR_KEY, SCOPE, EXPIRY) == token
    assert signing.valid(VECTOR_KEY, token, now, SCOPE)


def test_a_scoped_token_opens_only_its_scope(key, now):
    token = scoped(key, SCOPE, str(int(now) + 60))
    assert signing.valid(key, token, now, SCOPE)
    assert not signing.valid(key, token, now, "review/2026-01-02T0000Z")
    assert not signing.valid(key, token, now)


def test_an_unscoped_token_does_not_open_a_scope(key, now):
    expiry = str(int(now) + 60)
    unscoped = f"{expiry}.{hmac.new(key, expiry.encode(), 'sha256').hexdigest()}"
    assert signing.valid(key, unscoped, now)
    assert not signing.valid(key, unscoped, now, SCOPE)


def test_a_scoped_token_expires(key, now):
    token = scoped(key, SCOPE, str(int(now) + 60))
    assert not signing.valid(key, token, now + 60, SCOPE)

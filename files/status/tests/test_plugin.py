import hmac

import plugin
import pytest
import signing


def issue(key, now, ttl_seconds):
    expiry = str(int(now) + ttl_seconds)
    return f"{expiry}.{hmac.new(key, expiry.encode(), 'sha256').hexdigest()}"


def test_the_token_the_brain_issues_is_valid(key, now):
    token = (
        "1800000060.2fb32fb0678c9c0753cfae1a2e875fe0684806e33455eb707607d0a547c96722"
    )
    assert issue(key, now, 60) == token
    assert signing.valid(key, token, now)


def test_token_expires(key, now):
    token = issue(key, now, 60)
    assert not signing.valid(key, token, now + 60)
    assert signing.valid(key, token, now + 59)


def test_tampered_token_is_rejected(key, now):
    expiry, _, signature = issue(key, now, 60).partition(".")
    assert not signing.valid(key, f"{int(expiry) + 1}.{signature}", now)
    assert not signing.valid(key, f"{expiry}.{signature[:-1]}0", now)


def test_wrong_key_is_rejected(key, now):
    assert not signing.valid(b"other", issue(key, now, 60), now)


@pytest.mark.parametrize("token", ["", "abc", "123.", ".abc", "1٣.é", "x.y"])
def test_malformed_token_is_rejected(token, key, now):
    assert not signing.valid(key, token, now)


def test_authenticate_accepts_a_valid_token(key_parameter, key, now):
    token = issue(key, now, 60)
    assert plugin.authenticate({"x-camosur-token": token}) == "viewer"


def test_authenticate_rejects_missing_expired_and_forged(key_parameter, key, now):
    assert plugin.authenticate({}) is None
    assert plugin.authenticate({"x-camosur-token": issue(key, now, -1)}) is None
    assert plugin.authenticate({"x-camosur-token": issue(b"x", now, 60)}) is None


def test_the_key_is_read_once_per_container(key_parameter, key, now):
    token = issue(key, now, 60)
    assert plugin.authenticate({"x-camosur-token": token}) == "viewer"
    import boto3

    boto3.client("ssm").delete_parameter(Name="/camosur/status-key")
    assert plugin.authenticate({"x-camosur-token": token}) == "viewer"


DOCUMENT = {
    "as_of": "2027-01-15T08:00:00.000Z",
    "sections": {
        "presence": {
            "title": "Presence",
            "rows": [{"label": "State", "value": "here", "caption": "c"}],
        },
        "release": {"title": "Release", "rows": []},
        "spend": {"title": "Spend", "rows": []},
        "channels": {"title": "Channels", "rows": []},
        "activity": {"title": "Activity", "rows": []},
    },
}


def test_sections_are_exactly_five():
    assert set(plugin.sections()) == {
        "presence",
        "release",
        "spend",
        "channels",
        "activity",
    }


def test_each_section_is_what_the_brain_published(published):
    published(DOCUMENT)
    for name, collect in plugin.sections().items():
        assert collect() == DOCUMENT["sections"][name]


def test_the_object_is_read_once_per_request(published, monkeypatch):
    published(DOCUMENT)
    reads = []
    monkeypatch.setattr(
        plugin, "_read", lambda: reads.append(1) or DOCUMENT["sections"]
    )
    for collect in plugin.sections().values():
        collect()
    assert reads == [1]


@pytest.mark.parametrize(
    "name", ["presence", "release", "spend", "channels", "activity"]
)
def test_a_missing_object_reads_as_unavailable(published, name):
    section = plugin.sections()[name]()
    assert section["title"] == name.title()
    (row,) = section["rows"]
    assert (row["label"], row["value"]) == ("Status", "unavailable")
    assert row["caption"]


def test_a_damaged_object_or_a_missing_section_reads_as_unavailable(published):
    import boto3

    boto3.client("s3").put_object(
        Bucket="camosur-relay-test", Key="status/sections.json", Body=b"{"
    )
    assert plugin.sections()["spend"]()["rows"][0]["value"] == "unavailable"
    published({"as_of": "x", "sections": {"spend": DOCUMENT["sections"]["spend"]}})
    assert plugin.sections()["presence"]()["rows"][0]["value"] == "unavailable"
    assert plugin.sections()["spend"]() == DOCUMENT["sections"]["spend"]


def test_the_plugin_needs_no_table_or_budget_settings(published, monkeypatch):
    published(DOCUMENT)
    for name in ("TABLE_NAME", "TIMEZONE", "BUDGET_USD_PER_DAY", "SOFT_RATIO"):
        monkeypatch.delenv(name, raising=False)
    assert plugin.sections()["presence"]() == DOCUMENT["sections"]["presence"]


def test_authenticate_denies_when_the_key_cannot_be_read(monkeypatch):
    monkeypatch.setattr(signing, "_key", None)
    monkeypatch.setenv("STATUS_KEY_PARAMETER", "/missing")

    assert plugin.authenticate({"x-camosur-token": "1.abc"}) is None


def test_load_key_refreshes_after_ttl(key_parameter, key, now, monkeypatch):
    import boto3

    assert plugin.load_key() == key
    boto3.client("ssm").put_parameter(
        Name="/camosur/status-key",
        Value="rotated-key",
        Type="SecureString",
        Overwrite=True,
    )
    monkeypatch.setattr(plugin.time, "time", lambda: now + signing.KEY_TTL_SECONDS - 1)
    assert plugin.load_key() == key

    monkeypatch.setattr(plugin.time, "time", lambda: now + signing.KEY_TTL_SECONDS)
    assert plugin.load_key() == b"rotated-key"

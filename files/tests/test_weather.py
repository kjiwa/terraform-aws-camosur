import io
import json
import urllib.error
from urllib.parse import urlsplit

import weather


class FakeResponse(io.BytesIO):
    def __enter__(self):
        return self

    def __exit__(self, *args):
        self.close()


def test_validation_rejects_bad_inputs():
    assert weather.handler("bad", None)["error"]["Code"] == "ValidationException"
    assert (
        weather.handler({"action": "other"}, None)["error"]["Code"]
        == "ValidationException"
    )
    assert (
        weather.handler({"action": "geocode", "query": ""}, None)["error"]["Code"]
        == "ValidationException"
    )
    assert (
        weather.handler({"action": "geocode", "query": "a" * 81}, None)["error"]["Code"]
        == "ValidationException"
    )
    assert (
        weather.handler({"action": "geocode", "query": "seattle\x00"}, None)["error"][
            "Code"
        ]
        == "ValidationException"
    )
    assert (
        weather.handler({"action": "forecast", "latitude": True, "longitude": 0}, None)[
            "error"
        ]["Code"]
        == "ValidationException"
    )
    assert (
        weather.handler({"action": "forecast", "latitude": 91.0, "longitude": 0}, None)[
            "error"
        ]["Code"]
        == "ValidationException"
    )


def test_geocode_and_forecast_success(monkeypatch):
    seen = []

    def fake_urlopen(req, timeout=0):
        seen.append((req.full_url, timeout))
        if urlsplit(req.full_url).hostname == "geocoding-api.open-meteo.com":
            return FakeResponse(json.dumps({"results": [{"name": "Seattle"}]}).encode())
        return FakeResponse(json.dumps({"current": {"temperature_2m": 12.0}}).encode())

    monkeypatch.setattr(weather.urllib.request, "urlopen", fake_urlopen)

    geo = weather.handler({"action": "geocode", "query": "Seattle"}, None)
    assert geo == {"results": [{"name": "Seattle"}]}
    assert urlsplit(seen[0][0]).hostname == "geocoding-api.open-meteo.com"
    assert seen[0][1] == weather.FETCH_TIMEOUT

    fc = weather.handler(
        {"action": "forecast", "latitude": 47.6062, "longitude": -122.3321}, None
    )
    assert fc == {"current": {"temperature_2m": 12.0}}
    assert urlsplit(seen[1][0]).hostname == "api.open-meteo.com"


def test_fetch_errors_and_size_cap(monkeypatch):
    def boom(req, timeout=0):
        raise urllib.error.URLError("timed out")

    monkeypatch.setattr(weather.urllib.request, "urlopen", boom)
    assert (
        weather.handler({"action": "geocode", "query": "Seattle"}, None)["error"][
            "Code"
        ]
        == "FetchError"
    )

    monkeypatch.setattr(
        weather.urllib.request,
        "urlopen",
        lambda req, timeout=0: FakeResponse(b"x" * (weather.MAX_BYTES + 1)),
    )
    assert (
        weather.handler({"action": "geocode", "query": "Seattle"}, None)["error"][
            "Code"
        ]
        == "FetchError"
    )

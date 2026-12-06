"""Open-Meteo HTTPS proxy Lambda for IPv6-only EC2 hosts.

Ships alone as the function zip, so it imports only Python's standard library.
"""

from __future__ import annotations

import json
import urllib.error
import urllib.request
from urllib.parse import quote

MAX_QUERY_CHARS = 80
FETCH_TIMEOUT = 4
MAX_BYTES = 64 * 1024
USER_AGENT = "camosur-weather"

GEOCODE_URL = (
    "https://geocoding-api.open-meteo.com/v1/search"
    "?name={query}&count=3&language=en&format=json"
)
FORECAST_URL = (
    "https://api.open-meteo.com/v1/forecast"
    "?latitude={lat:.4f}&longitude={lon:.4f}"
    "&current=temperature_2m,apparent_temperature,relative_humidity_2m,"
    "weather_code,wind_speed_10m,wind_direction_10m"
    "&temperature_unit=celsius&wind_speed_unit=kmh"
)


def _error(code: str, message: str) -> dict:
    return {"error": {"Code": code, "Message": message}}


def _geocode_url(event: dict) -> tuple[str | None, dict | None]:
    query = event.get("query")
    if not isinstance(query, str):
        return None, _error("ValidationException", "query must be a string")
    cleaned = " ".join(query.split())
    if (
        not cleaned
        or len(cleaned) > MAX_QUERY_CHARS
        or any(ord(ch) < 32 or ch == "\x7f" for ch in cleaned)
    ):
        return None, _error(
            "ValidationException", "query must be a valid non-empty string"
        )
    return GEOCODE_URL.format(query=quote(cleaned, safe="")), None


def _forecast_url(event: dict) -> tuple[str | None, dict | None]:
    lat = event.get("latitude")
    lon = event.get("longitude")
    if (
        isinstance(lat, bool)
        or isinstance(lon, bool)
        or not isinstance(lat, int | float)
        or not isinstance(lon, int | float)
    ):
        return None, _error(
            "ValidationException", "latitude and longitude must be numbers"
        )
    lat_f = float(lat)
    lon_f = float(lon)
    if not (-90.0 <= lat_f <= 90.0) or not (-180.0 <= lon_f <= 180.0):
        return None, _error("ValidationException", "latitude or longitude out of range")
    return FORECAST_URL.format(lat=lat_f, lon=lon_f), None


def _build_url(event) -> tuple[str | None, dict | None]:
    if not isinstance(event, dict):
        return None, _error("ValidationException", "event must be a JSON object")
    action = event.get("action")
    if action == "geocode":
        return _geocode_url(event)
    if action == "forecast":
        return _forecast_url(event)
    return None, _error("ValidationException", f"unsupported action: {action!r}")


def handler(event, context):
    url, err = _build_url(event)
    if err is not None or url is None:
        return err
    req = urllib.request.Request(
        url,
        headers={"Accept": "application/json", "User-Agent": USER_AGENT},
    )
    try:
        with urllib.request.urlopen(req, timeout=FETCH_TIMEOUT) as resp:
            raw = resp.read(MAX_BYTES + 1)
    except (
        urllib.error.HTTPError,
        urllib.error.URLError,
        TimeoutError,
        OSError,
    ) as exc:
        return _error("FetchError", f"open-meteo request failed: {exc}")
    if len(raw) > MAX_BYTES:
        return _error("FetchError", "open-meteo response exceeded size limit")
    try:
        data = json.loads(raw.decode("utf-8"))
    except (UnicodeDecodeError, json.JSONDecodeError) as exc:
        return _error("FetchError", f"invalid JSON from open-meteo: {exc}")
    if not isinstance(data, dict):
        return _error("FetchError", "unexpected JSON root type from open-meteo")
    return data

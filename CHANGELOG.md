# Changelog

## [0.3.0] - 2026-12-03

- Add dedicated non-VPC Open-Meteo proxy Lambda (`${local.name}-weather`, `files/weather.py`) with logs-only IAM, `InvokeWeather` instance permission, and `weather_function` in `brain.json` so `!weather` works from IPv6-only EC2 hosts.

## [0.2.0] - 2026-12-03

- Add top-level `calendars` and per-network `networks[*].calendars` variables (`US`, `CA`, `GB`, `AU`, `INTL`) rendered into `brain.json`.

## [0.1.1] - 2026-12-03

- Replace `files/logo.svg` with the constructed three-lune SVG mark.
- Skip `privacy/denylist` on `dependabot[bot]` pull requests where repository secrets are unavailable.

## [0.1.0] - 2026-12-03

Initial release of the `terraform-aws-camosur` module.

- Single Spot EC2 instance over IPv6 with Litestream SQLite replication to a versioned S3 bucket.
- Dual-stack Bedrock Converse proxy Lambda (`converse.py`) for IPv6-only compute.
- Operational status page via `terraform-aws-status-page` and `files/status/` plugin.
- Optional CloudFront `/map/*` hex map hosting and optional Elastic IP reverse DNS.
- `examples/minimal` composition with `terraform-aws-keel` `dns`, `audit`, and `finops` modules.

# Changelog

## [0.8.1] - 2026-12-07

- Fix: 0.8.0 failed to apply, because CloudFront refuses `x-amz-content-sha256` in an origin request policy. The policy forwards no viewer header again; CloudFront reads the header from the POST itself when it signs.

## [0.8.0] - 2026-12-07

- `POST /review/<run>/answer` takes the owner's yes/no on a check from the review page. The token check is the page's own; the body is at most 256 bytes of `{check, verdict}`. The function puts `review/answers/<check>.json` in the data bucket for the brain (camosur 0.11.0 or later) and returns 204 (a repeated answer overwrites that object; a failed write gets 503); a bad body gets 400 and an oversized one 413. The page role gains `s3:PutObject` on `review/answers/*`.
- The `/review/*` behavior allows all seven methods, CloudFront's only set that includes POST; `cached_methods` stays `GET` and `HEAD`, and the cache policy still caches nothing.
- The report's CSP gains `script-src <hashes>; connect-src 'self'` when its `script-hashes` object metadata is only `'sha256-...'` sources, so the page's inline script runs and can post; otherwise the CSP is unchanged.

## [0.7.0] - 2026-12-07

- With `review` set, serve each run's report at `/review/<run>` on the distribution: a `${name}-review-page` Lambda (function URL with `AWS_IAM` behind OAC, with the `InvokeFunctionUrl` and `InvokeFunction` grants), an origin `review-page`, and a `/review/*` behavior that forwards only the query string `t`. The link is `?t=<expiry>.<hex HMAC-SHA256>` under the status key, and short enough for one IRC message.
- Signed links take an optional scope. The HMAC message is `<scope>\n<expiry>`, or `<expiry>` with no scope, so status tokens are unchanged and a status token does not open a review run. The review page requires scope `review/<run>`; camosur 0.10.2 or later issues it.
- `files/status/signing.py` owns the cached status key read, shared by the status plugin and the review page.
- The page has its own response headers policy (HSTS, nosniff, `no-referrer`, `DENY` framing), because the shared one overrides `Referrer-Policy` and would put the token in a same-origin `Referer`. It answers `HEAD`, 413 for a report over 5 MB (the function URL caps responses at 6 MB), and 503 when the key cannot be read, so a throttled SSM call does not read as an expired link. Its role may list `review/` so a missing run answers 404, not 403.

## [0.6.0] - 2026-12-07

- Add the optional `review` variable (default `null`, nothing created): a daily review Lambda (`${name}-review`, `files/review.py`) started by EventBridge Scheduler at `review.schedule` (default 04:45 in `timezone`). It installs the relay bucket's hash-locked `requirements.txt`, which must pin `camosur` 0.10.0 or later, restores the Litestream replica, runs `camosur review` and writes the run under `review/` in the data bucket. Runs expire after 90 days.
- With a `review` route in `routes`, the job ships a `camosur.toml` rendered from the routes and `review` settings and its role may invoke that route's model; without one the job runs without a judge.
- `brain.json` gains a `review` table (`bucket` and the knobs) when `review` is set, which turns the brain's import of runs on. The instance role already reads the data bucket, so it gains no permission.
- The review function joins the `Errors` and `Throttles` alarms to `alarm_topic_arn`.

## [0.5.0] - 2026-12-05

- **Breaking:** the status key is write-only and leaves state. Upgrading writes a fresh key once, so status links issued before it stop working; users request new ones. Raise the new `status_key_version` (default 1) to rotate it again. `random` 3.7 or later is required.
- Add a `model-errors` alarm on the brain's `converse result=error` warning (camosur 0.6.2 or later), sent to `alarm_topic_arn`.
- The `terraform-docs` pre-commit hook installs itself; `terraform-docs` no longer needs to be on `PATH`.

## [0.4.0] - 2026-12-05

- **Breaking:** the module no longer manages EBS default encryption; a `removed` block drops it from state and leaves the setting on. Before upgrading, declare `aws_ebs_encryption_by_default` in the root and import it (id `default`).
- Upgrading changes the launch template's user data, so the Auto Scaling group replaces the instance.
- Planning needs `cloudfront:ListCachePolicies` and `cloudfront:GetCachePolicy`: the managed cache policies are looked up by name.
- Add `Errors` and `Throttles` alarms on the Converse and weather Lambdas, sent to `alarm_topic_arn`.
- Pin `terraform-aws-keel` v0.5.0 and `terraform-aws-status-page` v0.13.0; the status key is unchanged. keel's `dns` module no longer takes the `aws.us_east_1` provider.
- Converse proxy: reuse one client with botocore retries off and a 105 s read timeout, retry up to three attempts only where Bedrock cannot have billed (throttled, unavailable, model not ready, unconnected), and return botocore failures as an error object, logging the class name.
- `relay-sync` fails on an unreadable ETag, holds a `flock` against a concurrent run and bounds its S3 and pip calls.
- The boot script stops on a failed instance id read and bounds its metadata requests.
- Move boot logic to `files/boot.sh`, `/etc/relay/env` to `files/relay.env.tftpl` and the sign-in page to `files/signin.html` and `files/signin.js`; rename the edge function template to `files/edge.js.tftpl`. The sign-in page follows the color scheme.
- Build ARNs from the current partition and the map bucket policy from a policy document.
- `examples/minimal` declares EBS default encryption and locks `camosur` 0.6.1 with hashes.
- CI: check lock file hashes per provider, generate the README module reference with terraform-docs, gate ruff complexity and one language per file, and widen Dependabot and test path coverage.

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

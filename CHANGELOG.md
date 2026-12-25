# Changelog

## [0.11.0] - 2026-12-24

- The example persona and lock file target camosur 0.19.0, which carries the West Marches game itself. Moving a caller to it: remove `margrave[camosur]` from the requirements, and rename the persona key `[activities.west_marches] camp` to `paused`.
- Litestream checks L0 retention hourly instead of every 15 seconds, which cuts about 11,500 S3 LIST requests a day. Compacted L0 files stay up to an hour longer; the 10-second sync is unchanged.
- status-page v0.18.0 and keel v0.15.0. The `<name>-availability` dashboard is gone; the status page shows the same data.

Upgrading from 0.10: no input changes. The plan destroys the dashboard, changes the availability function and its role, adds the AMI updater's refresh-reason parameter, and replaces the instance once (new user data, one IRC reconnect).

## [0.10.1] - 2026-12-15

- The review job runs the `camosur` command instead of a module path, so it works on camosur 0.18.0, which moved its packages under the `camosur` namespace.
- The example persona and lock file target camosur 0.18.0 with margrave 0.1.0, which carries the West Marches game. The persona's `camp` lines are under `[activities.west_marches]`.
- Moving a caller to camosur 0.18.0: move `[lines] camp` to `[activities.west_marches]` in the persona, and add `margrave[camosur]==0.1.0` to the requirements to keep the game and its `west_marches` route. `camosur check` rejects the release otherwise.

## [0.10.0] - 2026-12-14

Applying it replaces the instance once: user data changed.

- A network with `sasl_username` reads its password from the SecureString parameter `/<name>/sasl/<network>`. The operator creates the parameter; the module grants the instance `ssm:GetParameter` on exactly those parameters and starts the relay through `relay-secrets`, which exports each password into the variable camosur reads (`sasl_password_env`, else `CAMOSUR_SASL_PASSWORD_<NETWORK>`). Without a SASL network nothing changes.
- The journals of `relay-sync`, `litestream`, `camosur-restore`, `relay`, `brain` and the boot script reach the relay log group, in `<host>/<unit>` streams, every five minutes and once more when a boot fails. The `<name>-release-rejected` alarm now points there.
- User data is gzipped, which cloud-init unpacks: with the two new scripts it would pass the 16 KB EC2 allows.
- Boot installs the units before Python, so a failed package install is shipped too.

## [0.9.0] - 2026-12-07

Needs camosur 0.13.0 or later in `requirements`.

- **Breaking:** one `config` variable replaces `owner_handle`, `nicks`, `realname`, `owner_masks`, `default_chattiness`, `networks`, `ignore_prefixes`, `link_titles`, `calendars`, `timezone`, `disclosure`, `disclosure_note`, `reflection`, `routes`, `budget`, `catchup`, `slap`, `map` and `review`. It takes camosur's own keys and is uploaded as `config/camosur.json`, replacing `relay.json` and `brain.json`. Defaults, disclosure and validation are camosur's.
- **Breaking:** `review = { schedule = ... }` is `review_schedule`; the other review settings are `config.review`.
- **Breaking:** the map bucket and the `map_bucket_name` output are removed. Status, map and review files are all in the data bucket, and `/map/*` is always served from its `map/` prefix, which is all CloudFront may read.
- `relay-sync` runs `camosur check` on a new release and keeps the running one when it fails. A rejected release is not rebuilt until its inputs change, and raises the new `<name>-release-rejected` alarm.
- The review job reads the same `camosur.json` and judges through the Converse proxy; its role loses its direct Bedrock grants. `camosur review` writes under `review/` as before.
- The Converse proxy no longer takes `invoke_model` requests.

### Upgrading from 0.8

1. Compile `requirements` with `camosur[bedrock]==0.13.0`.
2. Move the removed variables into `config`:
   - `owner_handle` is `config.owner.handle`. Keep its value.
   - Top-level `nicks`, `realname` and `owner_masks` move into each `config.networks.<name>`.
   - A route is `"<model id>"` or `{ model, input_usd_per_mtok, output_usd_per_mtok, max_context_tokens }`. Drop `speaks` and `max_output_tokens`; `model_id` is `model`.
   - Drop `reflection.enabled` and `map`. The other variables keep their names under `config`, and values equal to camosur's defaults can be left out.
3. Before the first start, check what camosur 0.13.0 seeds. A config file now writes an always-on schedule when the database holds none (before, no schedule meant no windows). If `/msg <nick> schedule` lists no weekly windows and that is intended, store a schedule first. Leave `channels` out to keep the joined channels as they are.
4. Check the new config before applying it, with `persona.toml` beside it:

   ```sh
   terraform plan -out=tfplan
   terraform show -json tfplan | jq -r '.resource_changes[] | select(.type == "aws_s3_object" and .name == "config") | .change.after.content' > camosur.json
   camosur check --config camosur.json > /dev/null
   ```

5. If `map.enabled` was true, copy the published maps just before applying. The apply destroys the map bucket with everything in it; the new brain republishes open campaigns, but a closed campaign's page exists only there.

   ```sh
   aws s3 sync s3://<name>-map-<account-id>/map/ s3://<name>-data-<account-id>/map/
   ```

6. Plan and apply. Expected destroys and replacements: the map bucket with its policy, public access block and encryption settings; `config/brain.json`; and `config/relay.json`, replaced by `config/camosur.json`. The instance is refreshed once. The status page shows its sections as unavailable until the new brain publishes them.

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

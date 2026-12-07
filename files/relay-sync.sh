#!/bin/sh
# Installs the release in the bucket when it differs from the one running, and
# restarts Litestream, the relay and the brain if they run: on first boot they
# do not, so nothing starts before the database is restored. Needs
# RELAY_BUCKET and METRIC_NAMESPACE in the environment.
# AL2023 only: flock, mv -T, sha256sum and timeout are not POSIX.
set -eu

readonly PYTHON="python3.13"
# RELAY_ROOT and RELAY_LOCK_FILE are overridden only by the tests.
readonly ROOT="${RELAY_ROOT:-/opt/relay}"
readonly RELEASES_DIR="$ROOT/releases"
readonly CURRENT_LINK="$ROOT/current"
readonly STATE_FILE="$ROOT/state"
readonly REJECTED_FILE="$ROOT/rejected"
readonly LOCK_FILE="${RELAY_LOCK_FILE:-/run/relay-sync.lock}"
readonly AWS_TIMEOUT_SECONDS=120
readonly PIP_TIMEOUT_SECONDS=600

# The boot run and the timer share the release directory and the state file.
# The kernel drops the lock with the descriptor, however the run ends.
lock() {
  exec 9>"$LOCK_FILE"
  if ! flock -n 9; then
    printf 'relay-sync: cannot take %s; another run holds it\n' "$LOCK_FILE" >&2
    exit 1
  fi
}

# Captured first: a pipeline would hide a failed read behind an empty ETag.
etag() {
  _etag_raw="$(timeout "$AWS_TIMEOUT_SECONDS" aws s3api head-object --bucket "$RELAY_BUCKET" --key "$1" --query ETag --output text)" || return 1
  printf '%s\n' "$_etag_raw" | tr -d '"'
}

release_id() {
  _release_requirements="$(etag relay/requirements.txt)" || return 1
  _release_config="$(etag config/camosur.json)" || return 1
  _release_persona="$(etag config/persona.toml)" || return 1
  printf '%s%s%s' "$_release_requirements" "$_release_config" "$_release_persona" | sha256sum | cut -c1-16
}

fetch() {
  timeout "$AWS_TIMEOUT_SECONDS" aws s3 cp --only-show-errors "s3://$RELAY_BUCKET/$1" "$2"
}

build_release() {
  _build_dir="$RELEASES_DIR/$1"
  rm -rf "$_build_dir"
  mkdir -p "$_build_dir"
  fetch relay/requirements.txt "$_build_dir/requirements.txt"
  fetch config/camosur.json "$_build_dir/camosur.json"
  fetch config/persona.toml "$_build_dir/persona.toml"
  "$PYTHON" -m venv "$_build_dir/venv"
  timeout "$PIP_TIMEOUT_SECONDS" "$_build_dir/venv/bin/pip" install --quiet --require-hashes -r "$_build_dir/requirements.txt"
}

# A release its own camosur rejects never replaces the running one. The report
# on stdout names the owner masks, so only the errors reach the journal.
check_release() {
  "$RELEASES_DIR/$1/venv/bin/camosur" check --config "$RELEASES_DIR/$1/camosur.json" >/dev/null
}

# Published on every run, so the alarm holds until the inputs are fixed.
fail_rejected() {
  printf 'relay-sync: camosur check rejects release %s; fix the config or the requirements\n' "$1" >&2
  timeout "$AWS_TIMEOUT_SECONDS" aws cloudwatch put-metric-data --namespace "$METRIC_NAMESPACE" --metric-name ReleaseRejected --value 1 ||
    printf 'relay-sync: cannot publish the ReleaseRejected metric\n' >&2
  exit 1
}

# The verdict depends on the inputs alone, so a rejected release is not rebuilt.
reject() {
  printf '%s\n' "$1" >"$REJECTED_FILE"
  rm -rf "${RELEASES_DIR:?}/$1"
  fail_rejected "$1"
}

activate() {
  ln -sfn "$RELEASES_DIR/$1" "$CURRENT_LINK.new"
  mv -T "$CURRENT_LINK.new" "$CURRENT_LINK"
}

prune_releases() {
  for _prune_dir in "$RELEASES_DIR"/*; do
    [ -e "$_prune_dir" ] || continue
    case "$_prune_dir" in
      "$RELEASES_DIR/$1" | "$RELEASES_DIR/$2") ;;
      *) rm -rf "$_prune_dir" ;;
    esac
  done
}

main() {
  : "${RELAY_BUCKET:?}" "${METRIC_NAMESPACE:?}"
  lock
  _main_id="$(release_id)"
  _main_previous=""
  if [ -f "$STATE_FILE" ]; then
    _main_previous="$(cat "$STATE_FILE")"
  fi
  if [ "$_main_id" = "$_main_previous" ]; then
    return 0
  fi
  if [ -f "$REJECTED_FILE" ] && [ "$_main_id" = "$(cat "$REJECTED_FILE")" ]; then
    fail_rejected "$_main_id"
  fi
  build_release "$_main_id"
  check_release "$_main_id" || reject "$_main_id"
  activate "$_main_id"
  printf '%s\n' "$_main_id" >"$STATE_FILE"
  prune_releases "$_main_id" "$_main_previous"
  systemctl try-restart litestream.service relay.service brain.service
}

main "$@"

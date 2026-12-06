#!/bin/sh
# Installs the release in the bucket when it differs from the one running, and
# restarts Litestream, the relay and the brain if they run: on first boot they
# do not, so nothing starts before the database is restored. Needs
# RELAY_BUCKET in the environment.
# GNU userland only (AL2023): mv -T, sha256sum and timeout are not POSIX.
set -eu

readonly PYTHON="python3.13"
# RELAY_ROOT and RELAY_LOCK_DIR are overridden only by the tests.
readonly ROOT="${RELAY_ROOT:-/opt/relay}"
readonly RELEASES_DIR="$ROOT/releases"
readonly CURRENT_LINK="$ROOT/current"
readonly STATE_FILE="$ROOT/state"
# On tmpfs, so a lock left by a killed run does not outlive a reboot.
readonly LOCK_DIR="${RELAY_LOCK_DIR:-/run/relay-sync.lock}"
readonly S3_TIMEOUT_SECONDS=120
readonly PIP_TIMEOUT_SECONDS=600

# The boot run and the timer share the release directory and the state file.
lock() {
  if ! mkdir "$LOCK_DIR"; then
    printf 'relay-sync: cannot take %s; another run holds it\n' "$LOCK_DIR" >&2
    exit 1
  fi
  trap 'rmdir "$LOCK_DIR"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

# Captured first: a pipeline would hide a failed read behind an empty ETag.
etag() {
  _etag_raw="$(timeout "$S3_TIMEOUT_SECONDS" aws s3api head-object --bucket "$RELAY_BUCKET" --key "$1" --query ETag --output text)" || return 1
  printf '%s\n' "$_etag_raw" | tr -d '"'
}

release_id() {
  _release_requirements="$(etag relay/requirements.txt)" || return 1
  _release_relay_config="$(etag config/relay.json)" || return 1
  _release_brain_config="$(etag config/brain.json)" || return 1
  _release_persona="$(etag config/persona.toml)" || return 1
  printf '%s%s%s%s' "$_release_requirements" "$_release_relay_config" "$_release_brain_config" "$_release_persona" | sha256sum | cut -c1-16
}

fetch() {
  timeout "$S3_TIMEOUT_SECONDS" aws s3 cp --only-show-errors "s3://$RELAY_BUCKET/$1" "$2"
}

build_release() {
  _build_dir="$RELEASES_DIR/$1"
  rm -rf "$_build_dir"
  mkdir -p "$_build_dir"
  fetch relay/requirements.txt "$_build_dir/requirements.txt"
  fetch config/relay.json "$_build_dir/relay.json"
  fetch config/brain.json "$_build_dir/brain.json"
  fetch config/persona.toml "$_build_dir/persona.toml"
  "$PYTHON" -m venv "$_build_dir/venv"
  timeout "$PIP_TIMEOUT_SECONDS" "$_build_dir/venv/bin/pip" install --quiet --require-hashes -r "$_build_dir/requirements.txt"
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
  : "${RELAY_BUCKET:?}"
  lock
  _main_id="$(release_id)"
  _main_previous=""
  if [ -f "$STATE_FILE" ]; then
    _main_previous="$(cat "$STATE_FILE")"
  fi
  if [ "$_main_id" = "$_main_previous" ]; then
    return 0
  fi
  build_release "$_main_id"
  activate "$_main_id"
  printf '%s\n' "$_main_id" >"$STATE_FILE"
  prune_releases "$_main_id" "$_main_previous"
  systemctl try-restart litestream.service relay.service brain.service
}

main "$@"

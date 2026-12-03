#!/bin/sh
# Installs the release in the bucket when it differs from the one running, and
# restarts Litestream, the relay and the brain if they run: on first boot they
# do not, so nothing starts before the database is restored. Needs
# RELAY_BUCKET in the environment.
# GNU userland only (AL2023): mv -T and sha256sum are not POSIX.
set -eu

readonly PYTHON="python3.13"
readonly RELEASES_DIR="/opt/relay/releases"
readonly CURRENT_LINK="/opt/relay/current"
readonly STATE_FILE="/opt/relay/state"

etag() {
  aws s3api head-object --bucket "$RELAY_BUCKET" --key "$1" --query ETag --output text | tr -d '"'
}

release_id() {
  _release_requirements="$(etag relay/requirements.txt)"
  _release_relay_config="$(etag config/relay.json)"
  _release_brain_config="$(etag config/brain.json)"
  _release_persona="$(etag config/persona.toml)"
  printf '%s%s%s%s' "$_release_requirements" "$_release_relay_config" "$_release_brain_config" "$_release_persona" | sha256sum | cut -c1-16
}

fetch() {
  aws s3 cp --only-show-errors "s3://$RELAY_BUCKET/$1" "$2"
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
  "$_build_dir/venv/bin/pip" install --quiet --require-hashes -r "$_build_dir/requirements.txt"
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

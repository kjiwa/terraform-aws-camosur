#!/bin/sh
# Ships the new journal lines of the instance's units to CloudWatch Logs, one
# stream per unit. A line is shipped again when a run fails after sending it.
# Needs RELAY_LOG_GROUP in the environment.
# AL2023 only: journalctl, jq and timeout are not POSIX.
set -eu

# cloud-final carries the boot script's output. camosur ships its own log
# records; the relay and brain journals add what it prints before it can, such
# as a start that fails.
readonly UNITS="cloud-final relay-sync litestream camosur-restore relay brain"
# JOURNAL_SHIP_STATE is overridden only by the tests.
readonly STATE_DIR="${JOURNAL_SHIP_STATE:-/var/lib/journal-ship}"
readonly AWS_TIMEOUT_SECONDS=60
# PutLogEvents takes 1 MiB a call, of events within 24 hours of each other: 100
# events of 2000 characters stay under it at four bytes a character.
readonly BATCH_EVENTS=100
readonly MESSAGE_CHARS=2000

# One JSON array of events per line, each of one UTC day and in time order.
batches() {
  jq -c -n --argjson size "$BATCH_EVENTS" --argjson chars "$MESSAGE_CHARS" '[inputs | select(.MESSAGE != null) | {timestamp: (.__REALTIME_TIMESTAMP | tonumber / 1000 | floor), message: (.MESSAGE | if type == "string" then . else tojson end | .[0:$chars])} | select(.message != "")] | sort_by(.timestamp) | group_by(.timestamp / 86400000 | floor)[] | range(0; length; $size) as $i | .[$i:$i + $size]'
}

put_events() {
  timeout "$AWS_TIMEOUT_SECONDS" aws logs put-log-events --log-group-name "$RELAY_LOG_GROUP" --log-stream-name "$1" --log-events "file://$2" >/dev/null
}

# The cursor moves only after every batch is sent. Each step returns its own
# failure: main calls this where set -e does not reach.
ship() {
  _ship_cursor="$STATE_DIR/$1.cursor"
  _ship_stream="$(uname -n)/$1"
  rm -f "$_ship_cursor.new"
  if [ -f "$_ship_cursor" ]; then
    cp "$_ship_cursor" "$_ship_cursor.new" || return 1
  else
    # Fails when the stream exists, which a put then shows to be harmless.
    timeout "$AWS_TIMEOUT_SECONDS" aws logs create-log-stream --log-group-name "$RELAY_LOG_GROUP" --log-stream-name "$_ship_stream" 2>/dev/null || true
  fi
  # journalctl exits 1 for a unit that has never logged. --all: a field over
  # 4096 bytes is otherwise null.
  journalctl --cursor-file="$_ship_cursor.new" --output=json --all --no-pager --quiet "_SYSTEMD_UNIT=$1.service" >"$STATE_DIR/$1.journal" || true
  batches <"$STATE_DIR/$1.journal" >"$STATE_DIR/$1.batches" || return 1
  while IFS= read -r _ship_batch; do
    printf '%s\n' "$_ship_batch" >"$STATE_DIR/$1.events" || return 1
    put_events "$_ship_stream" "$STATE_DIR/$1.events" || return 1
  done <"$STATE_DIR/$1.batches"
  rm -f "$STATE_DIR/$1.journal" "$STATE_DIR/$1.batches" "$STATE_DIR/$1.events"
  [ ! -f "$_ship_cursor.new" ] || mv "$_ship_cursor.new" "$_ship_cursor"
}

main() {
  : "${RELAY_LOG_GROUP:?}"
  mkdir -p "$STATE_DIR"
  _main_status=0
  for _main_unit in $UNITS; do
    ship "$_main_unit" || _main_status=1
  done
  return "$_main_status"
}

main "$@"

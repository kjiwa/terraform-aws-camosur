#!/bin/sh
set -eu

readonly PROGRAM="${0##*/}"
AWK_COUNT="$(dirname -- "$0")/check-lock-hashes.awk"
readonly AWK_COUNT
# One h1 hash for each platform the examples are locked for.
readonly HASHES_PER_PROVIDER=3

_usage() {
  printf 'usage: %s <lock file>...\n' "$PROGRAM" >&2
}

_check_provider() {
  if [ "$3" -lt "$HASHES_PER_PROVIDER" ]; then
    printf '::error file=%s::expected at least %s h1 hashes for %s, found %s\n' \
      "$1" "$HASHES_PER_PROVIDER" "$2" "$3"
    return 1
  fi
}

_check_lock() {
  _cl_counts=$(awk -f "$AWK_COUNT" "$1") || {
    printf '%s: cannot read %s\n' "$PROGRAM" "$1" >&2
    exit 2
  }
  if [ -z "$_cl_counts" ]; then
    printf '::error file=%s::no provider blocks\n' "$1"
    exit 1
  fi
  _cl_status=0
  while read -r _cl_provider _cl_hashes; do
    _check_provider "$1" "$_cl_provider" "$_cl_hashes" || _cl_status=1
  done <<EOF
$_cl_counts
EOF
  [ "$_cl_status" -eq 0 ] || exit 1
}

main() {
  if [ "$#" -eq 0 ]; then
    _usage
    exit 2
  fi
  for _main_lock in "$@"; do
    _check_lock "$_main_lock"
  done
}

main "$@"

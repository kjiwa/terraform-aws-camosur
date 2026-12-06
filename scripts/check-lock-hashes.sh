#!/bin/sh
set -eu

readonly PROGRAM="${0##*/}"
# One h1 hash for each platform the examples are locked for.
readonly HASHES_PER_PROVIDER=3

_usage() {
  printf 'usage: %s <lock file>...\n' "$PROGRAM" >&2
}

# Prints the number of lines in file $2 that match $1.
_count() {
  _count_rc=0
  _count_n=$(grep -c -e "$1" -- "$2") || _count_rc=$?
  if [ "$_count_rc" -gt 1 ]; then
    printf '%s: cannot read %s\n' "$PROGRAM" "$2" >&2
    exit 2
  fi
  printf '%s\n' "$_count_n"
}

_check_lock() {
  _cl_providers=$(_count '^provider "' "$1") || exit "$?"
  _cl_hashes=$(_count '^    "h1:' "$1") || exit "$?"
  if [ "$_cl_providers" -eq 0 ] ||
    [ "$_cl_hashes" -lt $((_cl_providers * HASHES_PER_PROVIDER)) ]; then
    printf '::error file=%s::expected at least %s h1 hashes per provider (%s providers), found %s\n' \
      "$1" "$HASHES_PER_PROVIDER" "$_cl_providers" "$_cl_hashes"
    exit 1
  fi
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

#!/bin/sh
# Installs the pinned, checksummed terraform-docs on a Linux x86_64 CI runner,
# for the terraform_docs pre-commit hook.
set -eu

readonly PROGRAM="${0##*/}"
readonly VERSION="v0.24.0"
readonly ARCHIVE="terraform-docs-$VERSION-linux-amd64.tar.gz"
readonly SHA256="9005daf969de0b50134493a2c00078b49f5f5b39d021cda7c89bf4d4f3d776d3"
readonly URL="https://github.com/terraform-docs/terraform-docs/releases/download/$VERSION/$ARCHIVE"

_usage() {
  printf 'usage: %s <bin directory>\n' "$PROGRAM" >&2
}

_require_tools() {
  for _rt_tool in "$@"; do
    if ! command -v "$_rt_tool" >/dev/null 2>&1; then
      printf '%s is required but not installed\n' "$_rt_tool" >&2
      exit 1
    fi
  done
}

_download() {
  curl -fsSL --retry 3 --max-time 60 -o "$1" "$URL"
}

_verify() {
  printf '%s  %s\n' "$SHA256" "$1" | sha256sum -c - >/dev/null
}

_extract() {
  mkdir -p "$2"
  tar -xzf "$1" -C "$2" terraform-docs
}

main() {
  if [ "$#" -ne 1 ]; then
    _usage
    exit 2
  fi
  _require_tools curl sha256sum tar
  _main_work=$(mktemp -d "${TMPDIR:-/tmp}/terraform-docs.XXXXXX")
  trap 'rm -rf "$_main_work"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  _download "$_main_work/$ARCHIVE"
  _verify "$_main_work/$ARCHIVE"
  _extract "$_main_work/$ARCHIVE" "$1"
}

main "$@"

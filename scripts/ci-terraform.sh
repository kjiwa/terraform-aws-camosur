#!/bin/sh
set -eu

_require_tools() {
  for _rt_tool in "$@"; do
    if ! command -v "$_rt_tool" >/dev/null 2>&1; then
      printf '%s is required but not installed\n' "$_rt_tool" >&2
      exit 1
    fi
  done
}

# The root module declares configuration_aliases, so it validates only in context.
_validate_examples() {
  for _ve_example in examples/*/; do
    terraform -chdir="$_ve_example" init -backend=false -input=false
    terraform -chdir="$_ve_example" validate
  done
}

_test_module() {
  terraform init -backend=false -input=false
  terraform test
}

main() {
  _require_tools terraform
  cd "$(dirname -- "$0")/.."
  _validate_examples
  _test_module
}

main "$@"

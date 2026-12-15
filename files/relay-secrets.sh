#!/bin/sh
# Runs a command with each SASL password read from Parameter Store into the
# environment variable camosur expects, so no password is written to disk.
# RELAY_SASL_PARAMETERS holds space-separated <variable>=<parameter> pairs.
# AL2023 only: timeout is not POSIX.
set -eu

readonly AWS_TIMEOUT_SECONDS=30

read_parameter() {
  timeout "$AWS_TIMEOUT_SECONDS" aws ssm get-parameter --name "$1" --with-decryption --query Parameter.Value --output text
}

main() {
  for _main_pair in ${RELAY_SASL_PARAMETERS:?}; do
    _main_parameter="${_main_pair#*=}"
    if ! _main_value="$(read_parameter "$_main_parameter")"; then
      printf 'relay-secrets: cannot read %s; store the password there as a SecureString\n' "$_main_parameter" >&2
      exit 1
    fi
    export "${_main_pair%%=*}=$_main_value"
  done
  exec "$@"
}

main "$@"

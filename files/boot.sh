#!/bin/sh
# Boot glue: install the units, claim the Elastic IP if one is allocated,
# install Python, fetch the release, start Litestream, the relay and the brain,
# then complete the launch lifecycle hook. Terraform appends this file to the assignments in
# user_data.sh.tftpl.
set -eu

readonly ACTIVE_WAIT_SECONDS=2
readonly ACTIVE_WAIT_TRIES=30
readonly METADATA_TIMEOUT_SECONDS=5

# The dual-stack endpoints are reachable over IPv6; the IPv4-only defaults are
# not.
export AWS_DEFAULT_REGION="$REGION"
export AWS_USE_DUALSTACK_ENDPOINT=true

log() {
  echo "[user-data] $*" | tee -a /var/log/user-data.log >&2
}

# Boot runs once and nothing re-runs it, so a transient dnf or S3 failure
# would leave a healthy-looking instance with no relay.
retry() {
  _retry_tries=1
  until "$@"; do
    if [ "$_retry_tries" -ge 3 ]; then
      return 1
    fi
    _retry_tries=$((_retry_tries + 1))
    sleep 10
  done
}

fetch_instance_id() {
  _fetch_instance_id_token="$(curl -fsS --max-time "$METADATA_TIMEOUT_SECONDS" -X PUT -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' http://169.254.169.254/latest/api/token)" || return 1
  curl -fsS --max-time "$METADATA_TIMEOUT_SECONDS" -H "X-aws-ec2-metadata-token: $_fetch_instance_id_token" http://169.254.169.254/latest/meta-data/instance-id
}

# EIP_ALLOC is empty unless reverse_dns allocated an address. Reassociation
# takes the address from the instance this one replaces.
associate_eip() {
  [ -n "$EIP_ALLOC" ] || return 0
  log "Associating EIP $EIP_ALLOC..."
  _associate_eip_instance="$(retry fetch_instance_id)" || return 1
  retry aws ec2 associate-address \
    --allocation-id "$EIP_ALLOC" \
    --instance-id "$_associate_eip_instance" \
    --allow-reassociation
}

install_python() {
  log "Installing Python..."
  retry dnf install -y python3.13
}

write_files() {
  id relay >/dev/null 2>&1 || useradd --system --no-create-home relay
  mkdir -p /etc/relay /opt/relay/releases
  echo "$RELAY_ENV" | base64 -d >/etc/relay/env
  chown root:relay /etc/relay/env
  chmod 0640 /etc/relay/env
  echo "$SYNC_SCRIPT" | base64 -d >/usr/local/bin/relay-sync
  echo "$SECRETS_SCRIPT" | base64 -d >/usr/local/bin/relay-secrets
  echo "$JOURNAL_SCRIPT" | base64 -d >/usr/local/bin/journal-ship
  chmod 0755 /usr/local/bin/relay-sync /usr/local/bin/relay-secrets /usr/local/bin/journal-ship
  echo "$LITESTREAM_CONFIG" | base64 -d >/etc/litestream.yml
  echo "$RELAY_UNIT" | base64 -d >/etc/systemd/system/relay.service
  echo "$BRAIN_UNIT" | base64 -d >/etc/systemd/system/brain.service
  echo "$RESTORE_UNIT" | base64 -d >/etc/systemd/system/camosur-restore.service
  echo "$LITESTREAM_UNIT" | base64 -d >/etc/systemd/system/litestream.service
  echo "$SYNC_UNIT" | base64 -d >/etc/systemd/system/relay-sync.service
  echo "$SYNC_TIMER" | base64 -d >/etc/systemd/system/relay-sync.timer
  echo "$JOURNAL_UNIT" | base64 -d >/etc/systemd/system/journal-ship.service
  echo "$JOURNAL_TIMER" | base64 -d >/etc/systemd/system/journal-ship.timer
  systemctl daemon-reload
}

# The launch hook terminates an instance whose boot failed, and its journal
# with it. restart, not start: a run in flight may have read past the failure.
ship_failed_boot() {
  [ "$?" -eq 0 ] || systemctl restart journal-ship.service || true
}

# is-active with several units succeeds if any is active, so ask for each.
all_active() {
  for _all_active_unit in litestream relay brain; do
    systemctl is-active --quiet "$_all_active_unit.service" || return 1
  done
}

wait_active() {
  _wait_active_tries=0
  until all_active; do
    _wait_active_tries=$((_wait_active_tries + 1))
    if [ "$_wait_active_tries" -ge "$ACTIVE_WAIT_TRIES" ]; then
      log "litestream, relay and brain never became active"
      return 1
    fi
    sleep "$ACTIVE_WAIT_SECONDS"
  done
}

complete_hook() {
  log "Completing lifecycle hook..."
  _complete_hook_instance="$(retry fetch_instance_id)" || return 1
  retry aws autoscaling complete-lifecycle-action \
    --lifecycle-action-result CONTINUE \
    --lifecycle-hook-name "$HOOK_NAME" \
    --auto-scaling-group-name "$ASG_NAME" \
    --instance-id "$_complete_hook_instance"
}

enable_security_updates() {
  log "Installing dnf-automatic..."
  if retry dnf install -y dnf-automatic; then
    sed -i 's/^upgrade_type = .*/upgrade_type = security/' /etc/dnf/automatic.conf
    sed -i 's/^apply_updates = .*/apply_updates = yes/' /etc/dnf/automatic.conf
    systemctl enable --now dnf-automatic.timer
  else
    log "dnf-automatic install failed; continuing without unattended security updates"
  fi
}

main() {
  write_files
  trap ship_failed_boot EXIT
  systemctl enable --now journal-ship.timer
  install_python
  log "Fetching the release..."
  retry env RELAY_BUCKET="$BUCKET" METRIC_NAMESPACE="$METRIC_NAMESPACE" /usr/local/bin/relay-sync
  associate_eip
  systemctl enable --now litestream.service relay.service brain.service relay-sync.timer
  wait_active
  complete_hook
  enable_security_updates
  log "Done."
}

main "$@"

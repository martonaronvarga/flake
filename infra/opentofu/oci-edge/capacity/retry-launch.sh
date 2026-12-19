#!/usr/bin/env bash
set -Eeuo pipefail

attempts="${ATTEMPTS:-0}"
sleep_seconds="${SLEEP_SECONDS:-900}"
sleep_jitter="${SLEEP_JITTER:-100}"
ad_indices="${AD_INDICES:-0 1 2}"
var_file="${TF_VAR_FILE:-terraform.tfvars}"
backend_config="${TOFU_BACKEND_CONFIG:-}"
state_dir="${SCOUT_STATE_DIR:-/var/lib/gloam-a1-retry}"
metrics_dir="${SCOUT_METRICS_DIR:-/var/lib/gloam-a1-metrics}"
# Status values: 0 retrying, 1 acquired, 2 terminal failure.
status() {
  local temporary
  temporary="$(mktemp "$metrics_dir/.scout.XXXXXX")"
  printf 'gloam_a1_scout_status %s\ngloam_a1_scout_updated_seconds %s\n' "$1" "$(date +%s)" > "$temporary"
  chmod 0644 "$temporary"
  mv -f "$temporary" "$metrics_dir/scout.prom"
}
terminal() {
  echo "$*" >&2
  status 2
  exit 78
}
trap 'terminal "Unexpected scout failure at line $LINENO"' ERR

for value in "$attempts" "$sleep_seconds" "$sleep_jitter"; do
  [[ "$value" =~ ^[0-9]+$ && ${#value} -le 8 ]] || terminal "Invalid retry settings"
done
[[ -n "$ad_indices" ]] || terminal "No availability domains configured"
for ad in $ad_indices; do
  [[ "$ad" =~ ^[0-9]+$ && ${#ad} -le 2 ]] || terminal "Invalid AD index"
done
[[ -f "$var_file" ]] || terminal "Missing variable file: $var_file"
exec 9> "$state_dir/operation.lock"

# Read the authoritative file under the same lock used by applies and snapshots.
# Do not apply again once any managed instance is recorded, including a tainted
# or partially provisioned resource. Such a resource needs manual inspection.
guard_candidate() {
  local recorded
  if [[ -f "$state_dir/terraform.tfstate" ]]; then
    jq -e 'type == "object" and (.resources | type == "array") and all(.resources[]; type == "object" and (.instances | type == "array"))' "$state_dir/terraform.tfstate" >/dev/null || terminal "Invalid capacity state structure"
    recorded="$(jq -er '[.resources[]? | select(.mode == "managed" and .type == "oci_core_instance") | .instances[]?] | length' "$state_dir/terraform.tfstate")" || terminal "Invalid capacity state"
    if (( recorded > 0 )); then
      if jq -e '[.resources[]? | select(.mode == "managed" and .type == "oci_core_instance") | .instances[]?] | length == 1 and all(.[]; .status != "tainted" and .attributes.state == "RUNNING")' "$state_dir/terraform.tfstate" >/dev/null; then
        echo "A1 candidate already recorded as RUNNING; scouting complete."
        status 1
        exit 0
      fi
      terminal "Managed instance exists in ambiguous state; refusing further applies"
    fi
  fi
}

retryable() {
  # Only diagnostics count. Plans contain capacity_reservation_id and OCIDs,
  # neither of which says anything about the cause of an apply failure.
  local diagnostics
  diagnostics="$(awk '/^Error:/{printing=1} printing' "$1")"
  if grep -Eiq '401-|403-|NotAuthenticated|NotAuthorized|InvalidParameter|Invalid configuration|Invalid value|Invalid provider|Unsupported argument' <<< "$diagnostics"; then
    return 1
  fi
  grep -Eiq '^Error: (429-|5[0-9]{2}-)|out of host capacity|too many requests|throttl|i/o timeout|TLS handshake timeout|connection reset|temporary failure in name resolution|context deadline exceeded' <<< "$diagnostics" ||
    grep -Eiq 'lookup [^ ]+ on [^ ]+: server misbehaving' <<< "$(tr '\n' ' ' <<< "$diagnostics")"
}

run_tofu() {
  local log_file rc
  log_file="$(mktemp)"
  if tofu "$@" 2>&1 | tee "$log_file"; then
    rm -f "$log_file"
    return 0
  fi
  if retryable "$log_file"; then rc=75; else rc=78; fi
  rm -f "$log_file"
  return "$rc"
}

count=0
while :; do
  for ad_index in $ad_indices; do
    flock --exclusive --timeout 1200 9 || terminal "Timed out acquiring state lock"
    guard_candidate
    status 0
    init_args=(init -input=false -no-color -lockfile=readonly)
    if [[ -n "$backend_config" ]]; then init_args+=(-backend-config="$backend_config"); fi
    rc=0
    run_tofu "${init_args[@]}" || rc=$?
    if (( rc == 0 )); then
      echo "[$(date -u +%Y%m%dT%H%M%SZ)] trying A1 AD index $ad_index"
      run_tofu apply -input=false -no-color -auto-approve -lock-timeout=60s \
        -var-file="$var_file" -var="availability_domain_index=$ad_index" || rc=$?
      # Even a failed apply can leave a provisioned or tainted instance behind.
      guard_candidate
      if (( rc == 0 )); then terminal "Apply succeeded without a recorded RUNNING instance"; fi
    fi
    flock --unlock 9
    (( rc == 75 )) || terminal "Non-retryable OpenTofu failure; inspect the journal"
    status 0
    count=$((count + 1))
    if (( attempts != 0 && count >= attempts )); then
      echo "Reached ATTEMPTS=$attempts without capacity" >&2
      exit 75
    fi
    actual_sleep=$((sleep_seconds + RANDOM % (sleep_jitter + 1)))
    echo "Retryable OCI failure; sleeping ${actual_sleep}s"
    sleep "$actual_sleep"
  done
done

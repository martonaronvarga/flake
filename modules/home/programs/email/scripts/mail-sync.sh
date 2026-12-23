#!/usr/bin/env bash
set -euo pipefail

account="${1:-}"
tier="${2:-fast}"
scheduled="${3:-}"
case "$account:$tier" in
  personal:fast | personal:slow | work:fast | work:slow) ;;
  *)
    printf 'Usage: mail-sync {personal|work} [fast|slow]\n' >&2
    exit 2
    ;;
esac

state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/mail-sync"
mkdir -p "$state_dir"
chmod 0700 "$state_dir"
exec 9>"$state_dir/$account.lock"
retry_file="$state_dir/work.retry"
failures=0
retry_at=0
last_failure=""
if [[ "$account" == work ]]; then
  flock -w 30 9
  if [[ -r "$retry_file" ]]; then
    read -r failures retry_at last_failure < "$retry_file" || true
    [[ "$failures" =~ ^[0-5]$ ]] || failures=0
    [[ "$retry_at" =~ ^[1-9][0-9]{0,9}$ ]] || retry_at=0
  fi
  if [[ "$scheduled" == --scheduled ]] && (( retry_at > $(date +%s) )); then
    printf 'Work mail retry deferred until %s (%s).\n' "$(date -d "@$retry_at")" "$last_failure"
    exit 0
  fi
else
  flock 9
fi
export NOTMUCH_CONFIG="${XDG_CONFIG_HOME:-$HOME/.config}/notmuch/default/config"
sync_log="$(mktemp)"
trap 'rm -f "$sync_log"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

command=(mbsync "$account-$tier")
if [[ "$account" == work ]]; then command=(timeout --kill-after=5s 120s "${command[@]}"); fi
sync_status=0
if "${command[@]}" 2>&1 | tee "$sync_log"; then
  if grep -q '^Error:' "$sync_log"; then sync_status=1; fi
else
  statuses=("${PIPESTATUS[@]}")
  sync_status="${statuses[0]}"
  if (( sync_status == 0 )); then sync_status=1; fi
fi
if (( sync_status != 0 )); then
  if [[ "$account" == work ]]; then
    failure="synchronization"
    if (( sync_status == 124 || sync_status == 137 )) || grep -Eiq 'timed? out|timeout|socket error|no route|network is unreachable|connection refused|name resolution' "$sync_log"; then
      failure="connectivity"
    elif grep -Eiq 'certificate|TLS|SSL' "$sync_log"; then
      failure="TLS"
    elif grep -Eiq 'auth(entication)?[^:]* (failed|rejected)|login (failed|rejected)|AUTHENTICATIONFAILED' "$sync_log"; then
      failure="authentication"
    fi
    if (( failures < 5 )); then failures=$((failures + 1)); fi
    delay=$((120 << (failures - 1)))
    if (( delay > 1800 )); then delay=1800; fi
    printf '%s %s %s\n' "$failures" "$(( $(date +%s) + delay ))" "$failure" > "$retry_file.tmp"
    mv -T -- "$retry_file.tmp" "$retry_file"
    printf 'Work mail %s failure. Next automatic attempt in %s seconds.\n' "$failure" "$delay" >&2
  fi
  exit 1
fi

if [[ "$account" == work && -e "$retry_file" ]]; then unlink "$retry_file"; fi
flock "$state_dir/notmuch.lock" notmuch new

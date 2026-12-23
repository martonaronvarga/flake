#!/usr/bin/env bash
set -euo pipefail

forgejo=$1
vault=$2
metrics=$3
tmp=$(mktemp "$metrics/.backup-freshness.XXXXXXXX")
trap 'rm -f -- "$tmp"' EXIT

# Forgejo moves validated dumps out of its staging directory atomically.
if [[ -d "$forgejo" ]]; then
  newest=$(find "$forgejo" -maxdepth 1 -type f -name 'forgejo-dump-*.tar.zst' -size +0c -printf '%T@\n' | sort -n | tail -n 1)
  if [[ -n "$newest" ]]; then
    printf 'forgejo_dump_last_success_seconds %s\n' "${newest%.*}" >> "$tmp"
  fi
fi
if [[ -s "$vault/db.sqlite3" && -f "$vault/.last-success" ]]; then
  stat -c 'vaultwarden_backup_last_success_seconds %Y' "$vault/.last-success" >> "$tmp"
fi

# A restore drill, a mirror-only snapshot or maintenance must not reset the clock.
# Omit the series on read failure so the missing-data rule fires independently.
status=0
if completion=$(restic --no-lock --no-cache snapshots --json --host shade --path /persist/home/usu --latest 1 |
    jq -er '[.[] | select(.paths | index("/persist/home/usu")) | .summary.backup_end // empty] | max // empty') &&
    epoch=$(date --date="$completion" +%s); then
  printf 'shade_restic_last_success_seconds %s\n' "$epoch" >> "$tmp"
else
  echo "No readable completed Shade home snapshot" >&2
  status=1
fi

chmod 0644 "$tmp"
mv -T "$tmp" "$metrics/backup-freshness.prom"
exit "$status"

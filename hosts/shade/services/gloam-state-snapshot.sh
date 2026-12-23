#!/usr/bin/env bash
set -euo pipefail
destination=${2:?missing mirror destination}
install -d -m 0700 "$destination"
exec 9>"$destination/.pull.lock"
flock --exclusive --timeout 1200 9
# Recover an interrupted rotation made by the old two-rename implementation.
if [[ ! -e "$destination/current" && -d "$destination/current.old" ]]; then
  mv -T --no-copy "$destination/current.old" "$destination/current"
fi
staging="$(mktemp -d "$destination/.pull.XXXXXX")"
remote=$1
ssh_args=(-F /dev/null -o BatchMode=yes -o ConnectTimeout=15 -o ServerAliveInterval=15 -o ServerAliveCountMax=3 -i /persist/home/usu/.ssh/id_ed25519)
trap 'rm -rf "$staging"' EXIT
remote_state="$(ssh "${ssh_args[@]}" "$remote" \
  'for candidate in \
     /var/lib/gloam-a1-retry/terraform.tfstate \
     /opt/gloam/oci-edge/terraform.tfstate; do
     if sudo test -f "$candidate"; then
       printf %s "$candidate"
       break
     fi
   done')"
if [ -z "$remote_state" ]; then
  echo "No OpenTofu state is present on Ubuntu Gloam; preserving the existing mirror." >&2
  exit 1
fi
case "$remote_state" in
  /var/lib/gloam-a1-retry/terraform.tfstate|/opt/gloam/oci-edge/terraform.tfstate) ;;
  *) echo "Unexpected remote state path" >&2; exit 1 ;;
esac
# shellcheck disable=SC2029
ssh "${ssh_args[@]}" "$remote" "sudo flock --exclusive --timeout 1200 /var/lib/gloam-a1-retry/operation.lock cat '$remote_state'" \
  > "$staging/terraform.tfstate"
jq -se 'length == 1 and (.[0] | type == "object"
  and (.lineage | type == "string" and length > 0)
  and (.serial | type == "number" and . >= 0 and . == floor)
  and (.resources | type == "array"))' "$staging/terraform.tfstate" >/dev/null
previous="$destination/current/terraform.tfstate"
if [ -f "$previous" ] && ! jq -e --slurpfile previous "$previous" '
  ($previous | length == 1) and
  (.lineage == $previous[0].lineage) and
  ($previous[0].serial | type == "number") and
  (.serial >= $previous[0].serial)
' "$staging/terraform.tfstate" >/dev/null; then
  echo "Refusing to replace the Gloam mirror with an older state or a different lineage" >&2
  exit 1
fi
(cd "$staging" && sha256sum terraform.tfstate > SHA256SUMS)
jq -r '"serial=\(.serial) lineage=\(.lineage)"' \
  "$staging/terraform.tfstate" > "$staging/metadata"
chmod 0600 "$staging"/*
if [[ -d "$destination/current" ]]; then
  # Both directories are on the same filesystem. The EXIT trap removes the
  # superseded copy only after the new one has atomically replaced it.
  mv -T --exchange --no-copy "$staging" "$destination/current"
else
  mv -T --no-copy "$staging" "$destination/current"
  trap - EXIT
fi

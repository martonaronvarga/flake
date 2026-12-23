#!/usr/bin/env bash
set -euo pipefail
iface=$1
shift
stamp="$RUNTIME_DIRECTORY/restart"

healthy() {
  local target route
  for target in "$@"; do
    route=$(ip route get "$target" 2>/dev/null) || return 1
    [[ " $route " == *" dev $iface "* ]] || return 1
  done
}

# NetworkManager can send a burst of events while it is still installing routes.
for delay in 0 3 7; do
  sleep "$delay"
  if healthy "$@"; then exit 0; fi
done

if wg show "$iface" >/dev/null 2>&1 && ip link show up dev "$iface" | grep -q '<[^>]*UP'; then
  for target in "$@"; do
    if ! healthy "$target"; then
      # Add only a missing host route. Never overwrite another VPN's route.
      ip route add "$target" dev "$iface" metric 50 || true
    fi
  done
  if healthy "$@"; then exit 0; fi
  echo "Route conflict on a live tunnel. Inspect inner and outer routes with wireguard-diagnose." >&2
  exit 1
fi

# Avoid bouncing a healthy interface or starting a deliberately stopped unit.
unit="wg-quick-$iface.service"
if ! systemctl is-active --quiet "$unit" && ! systemctl is-failed --quiet "$unit"; then
  exit 0
fi
read -r uptime _ < /proc/uptime
now=${uptime%.*}
if [[ -f $stamp ]] && (( now - $(<"$stamp") < 900 )); then
  echo "WireGuard recovery is cooling down" >&2
  exit 1
fi
printf '%s\n' "$now" > "$stamp"
systemctl --no-block restart "$unit"

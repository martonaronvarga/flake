#!/usr/bin/env bash
# Run the real guard with no network access or changes to host services.
set -euo pipefail
guard=$(realpath "$1")
export RUNTIME_DIRECTORY
RUNTIME_DIRECTORY=$(mktemp -d)
trap 'rm -rf "$RUNTIME_DIRECTORY"' EXIT
cd "$RUNTIME_DIRECTORY"
sleep() { :; }
ip() {
  case "$1 $2" in
    "route get")
      if [[ -f ready ]]; then echo "$3 dev wg0"; else echo "$3 dev vpn0"; fi ;;
    "link show") echo '<UP>' ;;
    "route add") echo "$*" >> routes; touch ready ;;
    *) exit 5 ;;
  esac
}
wg() { [[ -f live ]]; }
systemctl() {
  case "$1" in
    is-active) return 0 ;;
    --no-block) echo "$*" >> restarts ;;
    *) exit 6 ;;
  esac
}
export -f sleep ip wg systemctl
run() { bash "$guard" wg0 10.200.200.2; }

touch live ready
run
test ! -e routes
rm ready
run
grep -qx 'route add 10.200.200.2 dev wg0 metric 50' routes
test ! -e restarts
rm live ready
run
if run; then exit 1; fi
test "$(wc -l < restarts)" -eq 1

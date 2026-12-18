#!/usr/bin/env bash
# Keep the Actions log alive during long, quiet Xcode builds; preserve the real exit status.
set -euo pipefail
if [ "$#" -lt 2 ]; then
  echo "usage: $0 LOG COMMAND [ARGUMENTS...]" >&2
  exit 2
fi
log=$1
shift
mkdir -p "$(dirname "$log")"
interval=${BITCHORD_BUILD_HEARTBEAT_SECONDS:-30}
case "$interval" in ''|*[!0-9]*|0) echo "Invalid heartbeat interval" >&2; exit 2 ;; esac
: > "$log"
"$@" > "$log" 2>&1 &
build_pid=$!
trap 'kill "$build_pid" 2>/dev/null || true; exit 130' INT
trap 'kill "$build_pid" 2>/dev/null || true; exit 143' TERM
while kill -0 "$build_pid" 2>/dev/null; do
  printf '[%s] Build running, log bytes: ' "$(date -u '+%H:%M:%S UTC')"
  wc -c < "$log" || true
  tail -n 3 "$log" | cut -c1-240 || true
  if command -v vm_stat >/dev/null; then
    vm_stat || true
    sysctl vm.swapusage || true
  fi
  df -h "$(dirname "$log")" || true
  sleep "$interval"
done
status=0
wait "$build_pid" || status=$?
if [ "$status" -ne 0 ]; then
  echo "=== Build failed (exit $status); compiler diagnostics ==="
  grep -n -C 2 -E '(: error: |fatal error:|\*\* (TEST )?BUILD FAILED \*\*|The following build commands failed:)' "$log" | head -n 120 || true
  tail -n 60 "$log" || true
else
  tail -n 10 "$log" || true
fi
exit "$status"

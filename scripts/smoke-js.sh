#!/usr/bin/env bash
# Live smoke test for the JavaScript and TypeScript examples.
#
# CI only checks syntax. This runs each example against the real API:
# it installs the example if needed (npm ci), runs `npm start` with a time
# limit, and passes it if it exits 0.
#
#   export ENVIO_API_TOKEN=...
#   scripts/smoke-js.sh           # every JS/TS example
#   scripts/smoke-js.sh 16 26     # only these numbers
#
# SMOKE_TIMEOUT sets the per-example limit in seconds (default 180).
set -u
cd "$(dirname "$0")/.."

if [ -z "${ENVIO_API_TOKEN:-}" ]; then
  echo "Set ENVIO_API_TOKEN first: https://docs.envio.dev/docs/HyperSync/api-tokens" >&2
  exit 1
fi

limit="${SMOKE_TIMEOUT:-180}"
logs="$(mktemp -d)"
failed=()

# Arguments for examples that need them.
args_for() {
  case "$1" in
    10-ts-wallet-erc20-activity) echo "-- 0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045" ;;
  esac
}

for dir in [0-9][0-9]-js-* [0-9][0-9]-ts-*; do
  if [ "$#" -gt 0 ]; then
    match=no
    for n in "$@"; do [ "${dir%%-*}" = "$n" ] && match=yes; done
    [ "$match" = yes ] || continue
  fi
  start=$(date +%s)
  (
    cd "$dir" &&
      { [ -d node_modules ] || npm ci --no-audit --no-fund --silent; } &&
      # perl's alarm is a portable timeout (macOS has no `timeout`).
      # shellcheck disable=SC2046
      perl -e 'alarm shift; exec @ARGV' "$limit" npm start --silent $(args_for "$dir")
  ) >"$logs/$dir.log" 2>&1
  rc=$?
  secs=$(($(date +%s) - start))
  if [ "$rc" -eq 0 ]; then
    echo "PASS  $dir (${secs}s)"
  else
    [ "$rc" -eq 142 ] && reason="timed out after ${limit}s" || reason="exit $rc"
    echo "FAIL  $dir ($reason)"
    tail -n 5 "$logs/$dir.log" | sed 's/^/      /'
    failed+=("$dir")
  fi
done

echo
echo "Logs: $logs"
if [ "${#failed[@]}" -gt 0 ]; then
  echo "${#failed[@]} failed: ${failed[*]}"
  exit 1
fi
echo "All passed."

#!/usr/bin/env bash
# Live smoke test for the JavaScript and TypeScript examples.
#
# CI only checks syntax. This runs each example against the real API:
# it installs the example if needed (npm ci) and runs `npm start` with a
# time limit. An example passes if it exits 0 and, when it prints a
# "Done. name=N ..." summary, the first count is not 0.
#
#   export ENVIO_API_TOKEN=...
#   scripts/smoke-js.sh           # every JS/TS example
#   scripts/smoke-js.sh 6 26      # only these numbers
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
ran=0

# Example numbers as two digits ("6" -> "06").
wanted=()
for n in "$@"; do
  case "$n" in
    *[!0-9]* | "") echo "Not an example number: $n" >&2; exit 1 ;;
  esac
  wanted+=("$(printf "%02d" "$((10#$n))")")
done

# Arguments for examples that need them.
args_for() {
  case "$1" in
    10-ts-wallet-erc20-activity) echo "-- 0xd8dA6BF26964aF9D7eEd9e03E53415D37aA96045" ;;
  esac
}

# Run a command with a time limit (macOS has no `timeout`). The command runs
# in its own process group, so on timeout node dies too, not just npm.
# Exits 142 on timeout.
run_with_timeout() {
  perl -e '
    my $limit = shift;
    my $pid = fork();
    die "fork: $!" unless defined $pid;
    if ($pid == 0) { setpgrp(0, 0); exec @ARGV or die "exec: $!"; }
    $SIG{ALRM} = sub { kill "TERM", -$pid; sleep 2; kill "KILL", -$pid; exit 142; };
    alarm $limit;
    waitpid($pid, 0);
    exit(($? & 127) ? 128 + ($? & 127) : $? >> 8);
  ' "$@"
}

for dir in [0-9][0-9]-js-* [0-9][0-9]-ts-*; do
  if [ "${#wanted[@]}" -gt 0 ]; then
    match=no
    for n in "${wanted[@]}"; do [ "${dir%%-*}" = "$n" ] && match=yes; done
    [ "$match" = yes ] || continue
  fi
  ran=$((ran + 1))
  log="$logs/$dir.log"
  start=$(date +%s)
  (
    cd "$dir" &&
      { [ -d node_modules ] || npm ci --no-audit --no-fund --silent; } &&
      # shellcheck disable=SC2046
      run_with_timeout "$limit" npm start --silent $(args_for "$dir")
  ) >"$log" 2>&1
  rc=$?
  secs=$(($(date +%s) - start))

  reason=""
  if [ "$rc" -eq 142 ]; then
    reason="timed out after ${limit}s"
  elif [ "$rc" -ne 0 ]; then
    reason="exit $rc"
  else
    # "Done. registrations=0" means the example ran but found nothing.
    first_count=$(grep -E '^Done' "$log" | tail -n 1 | grep -oE '[A-Za-z_]+=[0-9]+' | head -n 1)
    [ -n "$first_count" ] && [ "${first_count#*=}" = "0" ] && reason="empty result ($first_count)"
  fi

  if [ -z "$reason" ]; then
    echo "PASS  $dir (${secs}s)"
  else
    echo "FAIL  $dir ($reason)"
    tail -n 5 "$log" | sed 's/^/      /'
    failed+=("$dir")
  fi
done

echo
echo "Logs: $logs"
if [ "$ran" -eq 0 ]; then
  echo "No example matched: $*" >&2
  exit 1
fi
if [ "${#failed[@]}" -gt 0 ]; then
  echo "${#failed[@]} of $ran failed: ${failed[*]}"
  exit 1
fi
echo "All $ran passed."

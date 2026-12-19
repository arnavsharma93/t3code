#!/usr/bin/env bash
# Shared helpers for the iOS repro runs. Sourced, never run by itself.
set -euo pipefail

REPRO_OUT="${REPRO_OUT:-repro-out}"
APP_PATH="apps/mobile/.showcase/ios-derived-data/Build/Products/Debug-iphonesimulator/T3Code.app"

booted_udid() {
  xcrun simctl list devices booted -j | python3 -I -c \
    'import json,sys; d=json.load(sys.stdin)["devices"]; print(next(x["udid"] for r in d.values() for x in r if x["state"]=="Booted"))'
}

# Starts the app on the seeded thread for one JS state ("before" = main as is, "after" = main plus the fix).
# Leaves the simulator, Metro and the seeded server running, and sets UDID, SERVER_PORT and SERVER_BASE.
start_state() {
  local state="$1" log="$REPRO_OUT/$state/showcase.log"
  mkdir -p "$REPRO_OUT/$state/shots" "$REPRO_OUT/$state/trees"
  git checkout -q -- apps/mobile/src
  if [ "$state" = after ]; then git apply scripts/repro/fix.patch; fi
  git diff --stat -- apps/mobile/src | tee "$REPRO_OUT/$state/js-diff.txt"
  local args=(--platform ios --device iphone-6.9 --scene thread --appearance dark --theme t3-code --keep-running)
  if [ -d "$APP_PATH" ]; then args+=(--skip-build); fi
  # Output goes to a file, not a pipe: Metro and the servers outlive this command and would hold a pipe open.
  local rc=0
  T3_REPRO_HTML_THREAD=1 T3_REPRO_SCENE_TIMEOUT_MS=200000 pnpm screenshots:mobile "${args[@]}" >"$log" 2>&1 || rc=$?
  grep -v '[█▀▄]' "$log" | grep -iE 'error|did not render|Done\.|kept at|Bundled' | tail -20 || true
  echo "screenshots:mobile exit=$rc"
  if [ "$rc" -ne 0 ]; then
    collect_diagnostics "$state"
    exit "$rc"
  fi
  UDID="$(booted_udid)"
  local kept
  kept="$(grep -m1 'Showcase environments kept at' "$log")"
  # The first server, "Moonbase Terminal", holds the seeded thread; its folder is named by id.
  SERVER_PORT="$(printf '%s' "$kept" | sed -E 's/.*Moonbase Terminal:([0-9]+).*/\1/')"
  SERVER_BASE="$(printf '%s' "$kept" | sed -E 's/.*kept at ([^ ]+) .*/\1/')/environments/moonbase-terminal"
  echo "state=$state udid=$UDID server_port=$SERVER_PORT server_base=$SERVER_BASE"
  node scripts/repro/csp-check.ts "$SERVER_BASE" "$SERVER_PORT" | tee "$REPRO_OUT/$state/csp.txt"
}

stop_state() {
  local udid="$1" port="$2"
  xcrun simctl terminate "$udid" com.t3tools.t3code >/dev/null 2>&1 || true
  for p in "$port" 8199; do
    lsof -ti "tcp:$p" -sTCP:LISTEN | xargs kill >/dev/null 2>&1 || true
  done
  sleep 3
}

snap() { # snap <state> <step>
  local state="$1" step="$2"
  xcrun simctl io "$UDID" screenshot "$REPRO_OUT/$state/shots/step-$step.png" >/dev/null 2>&1
  axe describe-ui --udid "$UDID" >"$REPRO_OUT/$state/trees/step-$step.json" 2>"$REPRO_OUT/$state/trees/step-$step.err" || true
}

# What the simulator shows and logs when the app never reaches the thread.
collect_diagnostics() {
  local state="$1" dir="$REPRO_OUT/$state/diagnostics"
  mkdir -p "$dir"
  local udid
  udid="$(booted_udid 2>/dev/null || true)"
  [ -n "$udid" ] || return 0
  xcrun simctl io "$udid" screenshot "$dir/screen.png" >/dev/null 2>&1 || true
  axe describe-ui --udid "$udid" >"$dir/tree.json" 2>&1 || true
  xcrun simctl spawn "$udid" log show --last 15m --style compact \
    --predicate 'process == "T3Code" OR process == "ExpoDevelopmentClient"' >"$dir/app-log.txt" 2>&1 || true
  metro_probe >"$dir/metro-probe.txt" 2>&1 || true
  cat "$dir/metro-probe.txt"
  ls -la "$dir"
}

# How fast Metro answers the manifest request the dev client makes (it gives up after 10 s).
metro_probe() {
  curl -s -o /dev/null -m 60 -H 'expo-platform: ios' -H 'accept: application/expo+json,application/json' \
    -w 'metro manifest: HTTP %{http_code} in %{time_total}s\n' http://127.0.0.1:8199/ || echo "metro manifest: no answer in 60s"
  uptime; vm_stat | head -4; ps -axo pid,%cpu,%mem,rss,command | sort -k2 -nr | head -6 | cut -c1-140
}

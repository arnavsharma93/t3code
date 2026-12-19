#!/usr/bin/env bash
# Scripted mode: one paired install, filmed on main's JavaScript ("before") and again on main plus the fix ("after").
cd "$(git rev-parse --show-toplevel)"
source scripts/repro/rel/lib.sh
mkdir -p "$REPRO_OUT"
set +e
boot_device
start_server || exit 1
xcrun simctl spawn "$UDID" log stream --style compact --predicate 'process == "T3Code"' >"$REPRO_OUT/app-log.txt" 2>&1 &
LOGPID=$!

for state in before after; do
  dir="$REPRO_OUT/$state"; mkdir -p "$dir"
  log "=== $state: installing"
  xcrun simctl terminate "$UDID" "$APP_ID" >/dev/null 2>&1
  xcrun simctl install "$UDID" "$APPS/$state.app" || { log "install failed"; break; }
  xcrun simctl launch "$UDID" "$APP_ID" >"$dir/launch.txt" 2>&1
  if [ "$state" = before ]; then
    wait_text "No environments connected" 180 || { log "home screen not seen"; snap "$dir" 0 home-missing; break; }
    snap "$dir" 0 home-unpaired
    pair_now
    wait_text "Sample pages" 150 || { log "paired list not seen"; snap "$dir" 0 pair-failed; break; }
  else
    wait_text "Sample pages" 150 || { log "list not seen after reinstall"; snap "$dir" 0 list-missing; break; }
  fi
  snap "$dir" 1 home
  record_start "$dir/film.mp4"
  opened=0
  for try in 1 2 3 4 5 6; do
    tap_text "Sample pages" || log "tap on the thread failed (try $try)"
    if wait_text "Open Page one" 6; then opened=1; log "thread open after try $try"; break; fi
  done
  [ "$opened" = 1 ] || log "thread did not open"
  sleep 6
  snap "$dir" 2 thread-open
  sleep 4
  snap "$dir" 3 thread-still-open
  record_stop
  xcrun simctl terminate "$UDID" "$APP_ID" >/dev/null 2>&1
done
kill "$LOGPID" 2>/dev/null
xcrun simctl spawn "$UDID" log show --last 30m --style compact --predicate 'process == "T3Code"' >"$REPRO_OUT/app-log-show.txt" 2>&1
pkill -f scripts/repro/rel/serve.ts; pkill -f 'apps/server/src/bin.ts serve'
ls -la "$REPRO_OUT"/*/film.mp4

#!/usr/bin/env bash
# Scripted mode: walks the four html_render pages for "before" and "after" on one native build.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
source scripts/repro/lib.sh
mkdir -p "$REPRO_OUT"; axe --help >"$REPRO_OUT/axe-help.txt" 2>&1 || true; axe swipe --help >>"$REPRO_OUT/axe-help.txt" 2>&1 || true

for state in before after; do
  start_state "$state"
  film="$REPRO_OUT/$state/film.mp4"
  xcrun simctl io "$UDID" recordVideo --codec h264 --force "$film" >"$REPRO_OUT/$state/record.log" 2>&1 &
  rec=$!
  sleep 3
  step=0
  snap "$state" "$step"
  # Finger down reveals earlier messages; walk up to the top of the thread, then back down.
  for dir in up up up down down down; do
    step=$((step + 1))
    if [ "$dir" = up ]; then
      axe swipe --start-x 220 --start-y 300 --end-x 220 --end-y 750 --duration 0.7 --udid "$UDID" || true
    else
      axe swipe --start-x 220 --start-y 750 --end-x 220 --end-y 300 --duration 0.7 --udid "$UDID" || true
    fi
    sleep 3
    snap "$state" "$step"
  done
  kill -INT "$rec" || true
  wait "$rec" || true
  stop_state "$UDID" "$SERVER_PORT"
done
ls -la "$REPRO_OUT"/*/film.mp4

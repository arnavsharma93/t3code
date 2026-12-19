#!/usr/bin/env bash
# Shared helpers for the Release-build iPhone runs. Sourced, never run by itself.
set -uo pipefail
REPRO_OUT="${REPRO_OUT:-repro-out}"
APP_ID=com.t3tools.t3code
APP_DIR=apps/mobile/.repro/dd/Build/Products/Release-iphonesimulator/T3Code.app
APPS="$PWD/.repro-apps"      # before.app and after.app

log() { printf '[%s] %s\n' "$(date -u +%H:%M:%S)" "$*"; }

# Boots (creating if needed) a large iPhone on the newest iOS runtime; sets UDID.
boot_device() {
  UDID="$(python3 -I - <<'PY'
import json, subprocess, re
d = json.loads(subprocess.check_output(["xcrun","simctl","list","devices","available","-j"]))["devices"]
best = None
for rt, devs in d.items():
    m = re.search(r"iOS-(\d+)-(\d+)", rt)
    if not m: continue
    ver = (int(m.group(1)), int(m.group(2)))
    for x in devs:
        if re.fullmatch(r"iPhone 1\d Pro Max", x["name"]) or re.fullmatch(r"iPhone 1\d Plus", x["name"]):
            if best is None or ver > best[0]: best = (ver, x["udid"])
print(best[1] if best else "")
PY
)"
  if [ -z "$UDID" ]; then
    local rt; rt="$(xcrun simctl list runtimes -j | python3 -I -c 'import json,sys; r=[x for x in json.load(sys.stdin)["runtimes"] if x["platform"]=="iOS" and x["isAvailable"]]; print(r[-1]["identifier"])')"
    UDID="$(xcrun simctl create repro-iphone com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro-Max "$rt")"
  fi
  log "device $UDID"
  xcrun simctl boot "$UDID" 2>/dev/null || true
  xcrun simctl bootstatus "$UDID" -b >/dev/null 2>&1
  xcrun simctl status_bar "$UDID" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 --cellularBars 4 || true
  xcrun simctl ui "$UDID" appearance dark || true
  export UDID
}

tree() { axe describe-ui --udid "$UDID" 2>/dev/null; }
has_text() { tree | grep -qF -- "$1"; }
wait_text() { # wait_text <text> <seconds>
  local end=$((SECONDS + $2))
  while [ $SECONDS -lt $end ]; do has_text "$1" && return 0; sleep 3; done
  return 1
}
# AXe refuses input when the display has not redrawn for a second (slow runner, idle screen). While it
# works, flip the status bar's battery level so the display keeps producing frames.
jitter_start() {
  ( while :; do
      xcrun simctl status_bar "$UDID" override --batteryLevel 99 >/dev/null 2>&1
      xcrun simctl status_bar "$UDID" override --batteryLevel 100 >/dev/null 2>&1
    done ) &
  JIT=$!
}
jitter_stop() {
  kill "$JIT" 2>/dev/null; wait "$JIT" 2>/dev/null
  xcrun simctl status_bar "$UDID" override --batteryLevel 100 >/dev/null 2>&1
}
axe_in() { # axe_in <axe args>: one input with the jitter running; prints axe's output
  local rc
  jitter_start; sleep 0.6
  axe "$@" --udid "$UDID"; rc=$?
  jitter_stop
  return $rc
}
# Centre point (in points) of the first element whose label contains the text; exact=1 wants the whole label.
find_point() { # find_point <text> [exact]
  tree | python3 -I -c '
import json,sys
text, exact = sys.argv[1], len(sys.argv) > 2
def walk(n):
    if isinstance(n, list):
        for x in n:
            r = walk(x)
            if r: return r
    elif isinstance(n, dict):
        label = n.get("AXLabel") or ""
        f = n.get("frame")
        if f and f.get("width") and ((label == text) if exact else (text in label)):
            return "%d %d" % (f["x"] + f["width"] / 2, f["y"] + f["height"] / 2)
        for v in n.values():
            if isinstance(v, (list, dict)):
                r = walk(v)
                if r: return r
try:
    print(walk(json.load(sys.stdin)) or "")
except Exception:
    print("")
' "$@"
}
tap_text() { # tap_text <text> [exact]: find the label on screen and tap its centre
  local pt; pt="$(find_point "$@")"
  [ -n "$pt" ] || { log "no element with label '$1'"; return 1; }
  set -- $pt
  axe_in tap -x "$1" -y "$2" >>"$REPRO_OUT/taps.log" 2>&1
}

# snap <dir> <step> <note>: screenshot and accessibility tree.
snap() {
  mkdir -p "$1/shots" "$1/trees"
  xcrun simctl io "$UDID" screenshot "$1/shots/step-$2.png" >/dev/null 2>&1 || true
  tree >"$1/trees/step-$2.json" || true
  log "snap $1 step $2 ${3:-}"
}

start_server() { # start_server  -> SERVER_BASE, SERVER_PORT
  rm -f "$REPRO_OUT/server-info.json"
  (cd "$PWD" && nohup node scripts/repro/rel/serve.ts "$REPRO_OUT/server-info.json" >"$REPRO_OUT/server.log" 2>&1 &)
  local i
  for i in $(seq 1 120); do [ -s "$REPRO_OUT/server-info.json" ] && break; sleep 3; done
  [ -s "$REPRO_OUT/server-info.json" ] || { log "server never came up"; tail -30 "$REPRO_OUT/server.log"; return 1; }
  SERVER_BASE="$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["baseDir"])' "$REPRO_OUT/server-info.json")"
  SERVER_PORT="$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["port"])' "$REPRO_OUT/server-info.json")"
  export SERVER_BASE SERVER_PORT
  log "server on $SERVER_PORT"
  node scripts/repro/csp-check.ts "$SERVER_BASE" "$SERVER_PORT" | tee "$REPRO_OUT/csp.txt"
}

# Opens the pairing link. Issued only now, with a 30 minute life; the code is never printed.
pair_now() {
  local cred url enc
  cred="$(node apps/server/src/bin.ts auth pairing create --base-dir "$SERVER_BASE" --ttl 30m --json 2>/dev/null \
    | python3 -I -c 'import sys,json;t=sys.stdin.read();print(json.loads(t[t.index("{"):t.rindex("}")+1])["credential"])')"
  url="http://127.0.0.1:${SERVER_PORT}/#token=${cred}"
  enc="$(python3 -I -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' "$url")"
  xcrun simctl openurl "$UDID" "t3code://connections/new?pairingUrl=${enc}&autoConnect=1"
  # iOS asks "Open in T3 Code?" for a custom scheme.
  sleep 4
  dismiss_open_prompt
}

# Taps "Open" on iOS's link prompt, trying one route after another, and logs what each one said.
dismiss_open_prompt() {
  local L="$REPRO_OUT/prompt-taps.log" n=0 cmd
  mkdir -p "$REPRO_OUT"
  local attempts=(
    "tap_text Open exact"
    "axe_in tap -x 294 -y 515"
    "axe_in tap -x 294 -y 515 --tap-style simulator"
    "axe_in tap --label Open --element-type Button"
  )
  for cmd in "${attempts[@]}"; do
    has_text "Open in" || { log "prompt gone after $n attempts"; return 0; }
    n=$((n + 1))
    { echo "== attempt $n: $cmd"; $cmd; echo "exit=$?"; } >>"$L" 2>&1
    sleep 3
    xcrun simctl io "$UDID" screenshot "$REPRO_OUT/prompt-after-attempt-$n.png" >/dev/null 2>&1 || true
  done
  has_text "Open in" && log "prompt still there after $n attempts" || log "prompt gone after $n attempts"
  return 0
}

# Removes pairing tokens from every text file that gets uploaded.
sanitize() {
  find "$REPRO_OUT" -type f \( -name '*.txt' -o -name '*.log' -o -name '*.json' \) -print0 \
    | xargs -0 sed -i '' -E 's/(token(=|%3D|":"))[A-Za-z0-9_-]{8,}/\1REDACTED/g' 2>/dev/null || true
}

record_start() { xcrun simctl io "$UDID" recordVideo --codec h264 --force "$1" >"$1.log" 2>&1 & REC=$!; sleep 3; }
record_stop() { kill -INT "$REC" 2>/dev/null || true; wait "$REC" 2>/dev/null || true; }

swipe_down() { axe_in swipe --start-x 220 --start-y 300 --end-x 220 --end-y 750 --duration 0.7 >>"$REPRO_OUT/taps.log" 2>&1 || true; }  # finger down: earlier messages
swipe_up()   { axe_in swipe --start-x 220 --start-y 750 --end-x 220 --end-y 300 --duration 0.7 >>"$REPRO_OUT/taps.log" 2>&1 || true; }

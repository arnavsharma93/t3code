#!/usr/bin/env bash
# Driven mode, runner side. One state (before or after) boots to the paired home screen; then, step by step,
# it publishes a screenshot and the accessibility tree to branch driven/<run id> and waits for the next action
# there. Actions are JSON from a fixed list; validate.py turns them into plain numbers, no text is ever run.
cd "$(git rev-parse --show-toplevel)"
source scripts/repro/rel/lib.sh
mkdir -p "$REPRO_OUT"
set +e
STATE="$(sed -nE 's/^state=(before|after|both)$/\1/p' driven-start.txt | head -1)"
[ -n "$STATE" ] || { log "driven-start.txt has no valid state"; exit 1; }
BR="driven/$GITHUB_RUN_ID"
git config core.hooksPath /dev/null   # the install sets up repo hooks (vp staged) that would reject these commits
git config user.name "repro bot"; git config user.email "repro-bot@users.noreply.github.com"
git checkout -q -b "$BR" || exit 1
mkdir -p drive-steps
printf 'state=%s\nrun=%s\n' "$STATE" "$GITHUB_RUN_ID" >drive-steps/info.txt
git add drive-steps; git commit -qm "driven run $GITHUB_RUN_ID ($STATE)" || log "commit failed"
push() { local i; for i in 1 2 3 4; do git pull -q --rebase origin "$BR" 2>/dev/null; git push -q origin "HEAD:refs/heads/$BR" 2>&1 | tail -2; [ "${PIPESTATUS[0]}" = 0 ] && return 0; sleep 2; done; return 1; }
push || { log "could not push the driven branch"; exit 1; }

boot_device
start_server || exit 1
xcrun simctl spawn "$UDID" log stream --style compact --predicate 'process == "T3Code"' >"$REPRO_OUT/app-log.txt" 2>&1 &
LOGPID=$!
PHASES=("$STATE"); [ "$STATE" = both ] && PHASES=(before after)
xcrun simctl install "$UDID" "$APPS/${PHASES[0]}.app" || { log "install failed"; exit 1; }
xcrun simctl launch "$UDID" "$APP_ID" >"$REPRO_OUT/launch.txt" 2>&1
wait_text "No environments connected" 180 || { log "home screen not seen"; exit 1; }
pair_now
wait_text "Sample pages" 150 || { log "paired list not seen"; exit 1; }
record_start "$REPRO_OUT/film.mp4"
log "ready: $STATE, at the home screen, paired, thread in the list"

START=$SECONDS
N=0
for PHASE in "${PHASES[@]}"; do
  if [ "$PHASE" != "${PHASES[0]}" ]; then
    # second phase: the other build goes over the paired one (no uninstall), back to the home screen
    xcrun simctl terminate "$UDID" "$APP_ID" >/dev/null 2>&1
    xcrun simctl install "$UDID" "$APPS/$PHASE.app" && xcrun simctl launch "$UDID" "$APP_ID" >>"$REPRO_OUT/launch.txt" 2>&1
    wait_text "Sample pages" 150 || { log "list not seen in phase $PHASE"; break; }
    log "phase $PHASE ready"
  fi
  while [ "$N" -lt 25 ]; do
    N=$((N + 1))
    [ $((SECONDS - START)) -lt 2400 ] || { log "40 minutes used"; break 2; }
    d="drive-steps/$N"; mkdir -p "$d"
    echo "$PHASE" >"$d/phase.txt"
    xcrun simctl io "$UDID" screenshot "$d/shot.png" >/dev/null 2>&1
    tree >"$d/tree.json"
    git add drive-steps; git commit -qm "step $N" || log "commit failed (step $N)"; push || log "push failed (step $N)"
    log "step $N ($PHASE) published, waiting for actions/$N.json"
    rm -f "$RUNNER_TEMP/action.json"; end=$((SECONDS + 300))
    while [ $SECONDS -lt $end ]; do
      git fetch -q origin "$BR" 2>/dev/null && git show "FETCH_HEAD:actions/$N.json" >"$RUNNER_TEMP/action.json" 2>/dev/null && [ -s "$RUNNER_TEMP/action.json" ] && break
      rm -f "$RUNNER_TEMP/action.json"; sleep 5
    done
    [ -s "$RUNNER_TEMP/action.json" ] || { log "no action within 5 minutes, ending"; break 2; }
    cmd="$(python3 -I scripts/repro/driven/validate.py "$RUNNER_TEMP/action.json" "$d/tree.json" 2>"$RUNNER_TEMP/why.txt")"
    if [ -z "$cmd" ]; then log "step $N refused: $(head -c 200 "$RUNNER_TEMP/why.txt")"; echo "refused: $(head -c 200 "$RUNNER_TEMP/why.txt")" >"$d/result.txt"; continue; fi
    read -r verb a b c e <<<"$cmd"
    for v in "$a" "$b" "$c" "$e"; do [ -z "$v" ] || [[ "$v" =~ ^[0-9]+$ ]] || { log "bad number, ending"; verb=done; }; done
    log "step $N: $verb $a $b $c $e"
    case "$verb" in
      tap) axe_in tap -x "$a" -y "$b" >>"$REPRO_OUT/taps.log" 2>&1; echo "tap $a $b" >"$d/result.txt" ;;
      swipe) axe_in swipe --start-x "$a" --start-y "$b" --end-x "$c" --end-y "$e" --duration 0.7 >>"$REPRO_OUT/taps.log" 2>&1; echo "swipe" >"$d/result.txt" ;;
      wait) sleep "$a"; echo "waited $a" >"$d/result.txt" ;;
      *) echo "done" >"$d/result.txt"; break ;;
    esac
    sleep 3
  done
done
record_stop
touch drive-steps/finished
git add drive-steps; git commit -qm "finished" || log "commit failed (finished)"; push
xcrun simctl terminate "$UDID" "$APP_ID" >/dev/null 2>&1
kill "$LOGPID" 2>/dev/null
pkill -f scripts/repro/rel/serve.ts; pkill -f 'apps/server/src/bin.ts serve'

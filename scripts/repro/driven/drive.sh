#!/usr/bin/env bash
# Driven iPhone run, this Mac's side. Needs: git over ssh to the fork, gh logged in, python3.
#   drive.sh start before|after|both   start a run (both: the before app first, then, after you send done, the after app over it) (about 20 minutes until the first screen)
#   drive.sh next                 wait for the next screen; prints what is on it and where its screenshot is
#   drive.sh act '<json>'         do one action; then run next again
#   drive.sh finish               stop and delete the run's branch
# Actions (JSON, nothing else is accepted):
#   {"do":"tap","label":"Search"}   {"do":"tap","x":220,"y":400}   {"do":"swipe","dir":"up|down|left|right"}
#   {"do":"wait","seconds":5}   {"do":"back"}   {"do":"done"}
set -uo pipefail
FORK=arnavsharma93/t3code
BRANCH=repro/ios-inline-iframes
DIR="${DRIVE_DIR:-$HOME/.cache/t3-ios-drive}"
REPO="$DIR/repo"
mkdir -p "$DIR"
say() { printf '%s\n' "$*"; }
need_repo() {
  if [ ! -d "$REPO/.git" ]; then git clone -q --depth 1 --branch "$BRANCH" "git@github.com:$FORK.git" "$REPO" || exit 1; fi
}
sync_branch() { # sync_branch <branch>
  git -C "$REPO" fetch -q origin "$1" 2>/dev/null || return 1
  git -C "$REPO" checkout -q -B "$1" FETCH_HEAD
}
cmd="${1:-}"; shift || true
case "$cmd" in
start)
  state="${1:-}"; [ "$state" = before ] || [ "$state" = after ] || [ "$state" = both ] || { say "usage: drive.sh start before|after|both"; exit 2; }
  need_repo
  git -C "$REPO" fetch -q origin "$BRANCH" && git -C "$REPO" checkout -q -B "$BRANCH" "origin/$BRANCH"
  printf 'state=%s\nnonce=%s\n' "$state" "$(date +%s)" >"$REPO/driven-start.txt"
  git -C "$REPO" add driven-start.txt
  git -C "$REPO" -c core.hooksPath=/dev/null commit -qm "driven run: $state"
  git -C "$REPO" push -q origin "HEAD:refs/heads/$BRANCH" || { say "push refused"; exit 1; }
  sha="$(git -C "$REPO" rev-parse HEAD)"
  run=""
  for i in $(seq 1 20); do
    run="$(gh run list --repo "$FORK" --workflow ios-driven.yml --branch "$BRANCH" --json databaseId,headSha --jq ".[] | select(.headSha==\"$sha\") | .databaseId" | head -1)"
    [ -n "$run" ] && break; sleep 6
  done
  [ -n "$run" ] || { say "the run did not start"; exit 1; }
  echo "$run" >"$DIR/run"; echo 1 >"$DIR/step"; rm -rf "$DIR/out"; mkdir -p "$DIR/out"
  say "run $run started (https://github.com/$FORK/actions/runs/$run); the first screen takes about 20 minutes. Now: drive.sh next"
  ;;
next)
  [ -s "$DIR/run" ] || { say "no run; start one first"; exit 2; }
  run="$(cat "$DIR/run")"; n="$(cat "$DIR/step")"; br="driven/$run"
  end=$((SECONDS + 3300)); ended=0
  while [ $SECONDS -lt $end ]; do
    if sync_branch "$br" && [ -f "$REPO/drive-steps/$n/shot.png" ]; then break; fi
    if [ -f "$REPO/drive-steps/finished" ]; then say "the run has finished (no more screens)"; exit 3; fi
    st="$(gh run view "$run" --repo "$FORK" --json status --jq .status 2>/dev/null)"
    if [ "$st" = completed ]; then
      ended=$((ended + 1)); [ "$ended" -ge 4 ] && { say "the run has ended"; exit 3; }
    else ended=0; fi
    sleep 8
  done
  [ -f "$REPO/drive-steps/$n/shot.png" ] || { say "timed out waiting for screen $n"; exit 1; }
  cp -f "$REPO/drive-steps/$n/shot.png" "$DIR/out/step-$n.png"
  [ -f "$REPO/drive-steps/$((n - 1))/result.txt" ] && say "last action: $(cat "$REPO/drive-steps/$((n - 1))/result.txt")"
  [ -f "$REPO/drive-steps/$n/phase.txt" ] && say "app: $(cat "$REPO/drive-steps/$n/phase.txt")"
  say "screen $n: $DIR/out/step-$n.png"
  say "things on the screen (label at x,y in points):"
  python3 -I - "$REPO/drive-steps/$n/tree.json" <<'PY'
import json, sys
seen = set()
def walk(n):
    if isinstance(n, list):
        for x in n: walk(x)
    elif isinstance(n, dict):
        l, f = n.get("AXLabel"), n.get("frame")
        if l and f and f.get("width"):
            k = (l, int(f["x"]), int(f["y"]))
            if k not in seen:
                seen.add(k); print("  %s @ %d,%d" % (l[:60], f["x"] + f["width"] / 2, f["y"] + f["height"] / 2))
        for v in n.values():
            if isinstance(v, (list, dict)): walk(v)
try:
    walk(json.load(open(sys.argv[1])))
except Exception:
    print("  (no tree)")
PY
  ;;
act)
  [ -s "$DIR/run" ] || { say "no run; start one first"; exit 2; }
  json="${1:-}"; run="$(cat "$DIR/run")"; n="$(cat "$DIR/step")"
  printf '%s' "$json" >"$DIR/action.json"
  python3 -I "$REPO/scripts/repro/driven/validate.py" "$DIR/action.json" >/dev/null || exit 2
  sync_branch "driven/$run" || { say "the run's branch is not there"; exit 1; }
  mkdir -p "$REPO/actions"; cp -f "$DIR/action.json" "$REPO/actions/$n.json"
  git -C "$REPO" add actions
  git -C "$REPO" -c core.hooksPath=/dev/null commit -qm "action $n"
  for i in 1 2 3 4; do
    git -C "$REPO" pull -q --rebase origin "driven/$run" 2>/dev/null
    git -C "$REPO" push -q origin "HEAD:refs/heads/driven/$run" && break; sleep 2
  done
  echo $((n + 1)) >"$DIR/step"
  say "sent action $n; now: drive.sh next"
  ;;
finish)
  [ -s "$DIR/run" ] || { say "no run"; exit 0; }
  run="$(cat "$DIR/run")"
  gh run cancel "$run" --repo "$FORK" >/dev/null 2>&1 || true
  git -C "$REPO" push -q origin --delete "driven/$run" 2>/dev/null && say "deleted branch driven/$run" || say "branch driven/$run was already gone"
  rm -f "$DIR/run" "$DIR/step"
  ;;
*) sed -n 2,12p "$0"; exit 2 ;;
esac

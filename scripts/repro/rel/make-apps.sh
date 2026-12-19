#!/usr/bin/env bash
# Builds the production bundle for "before" (main) and "after" (main + the fix), and puts each into a copy of the one native build.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
source scripts/repro/rel/lib.sh
mkdir -p "$REPRO_OUT/bundles" "$APPS"
[ -d "$APP_DIR" ] || { echo "no native build at $APP_DIR"; exit 1; }
git checkout -q -- apps/mobile/src
for state in ${STATES:-before after}; do
  [ "$state" = after ] && git apply scripts/repro/fix.patch
  scripts/repro/rel/bundle.sh "$REPRO_OUT/bundles/$state" >"$REPRO_OUT/bundles/$state.log" 2>&1 || { tail -30 "$REPRO_OUT/bundles/$state.log"; exit 1; }
  git checkout -q -- apps/mobile/src
  rm -rf "$APPS/$state.app"; cp -R "$APP_DIR" "$APPS/$state.app"
  cp -f "$REPRO_OUT/bundles/$state/main.jsbundle" "$APPS/$state.app/main.jsbundle"
  codesign --force --sign - --deep "$APPS/$state.app" >"$REPRO_OUT/bundles/$state.codesign.log" 2>&1 || echo "codesign failed (see log), continuing"
done
{
  echo "sha256 of the embedded JavaScript bundle (Hermes bytecode):"
  shasum -a 256 "$APPS/before.app/main.jsbundle" "$APPS/after.app/main.jsbundle"
  echo "new originWhitelist list in the Metro output (before main.js, after main.js):"
  for state in before after; do printf '%s: ' "$state"; grep -c 't[0-9]* = \["http://\*", "https://\*", "about:srcdoc"\]' "$REPRO_OUT/bundles/$state/main.js" || true; done
  echo "files that differ between the two apps (expect main.jsbundle and the code signature only):"
  diff -rq "$APPS/before.app" "$APPS/after.app" || true
} | tee "$REPRO_OUT/bundle-proof.txt"
rm -rf "$REPRO_OUT"/bundles/*/main.js "$REPRO_OUT"/bundles/*/assets

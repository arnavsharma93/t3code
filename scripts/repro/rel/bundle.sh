#!/usr/bin/env bash
# Makes the production JavaScript bundle the way Xcode's Release build does (react-native-xcode.sh):
# Metro bundle with --dev false and --minify false, then hermesc -O into Hermes bytecode.
# Usage: bundle.sh <out-dir>   (run from the repo root, with the JS state to bundle checked out)
set -euo pipefail
out="$(cd "$1" 2>/dev/null && pwd || (mkdir -p "$1" && cd "$1" && pwd))"; mkdir -p "$out/assets"
root="$(git rev-parse --show-toplevel)"
cd "$root/apps/mobile"
export NODE_ENV=production APP_VARIANT=production EXPO_NO_GIT_STATUS=1 CI=1
export T3CODE_MOBILE_UPDATES_ENABLED=0 MOBILE_VERSION_POLICY=appVersion EXPO_PUBLIC_T3_BEHAVIOR_PROBE=1
rn_dir="$(node -p "require('path').dirname(require.resolve('react-native/package.json'))")"
entry="$(node -e "require('expo/scripts/resolveAppEntry')" "$PWD" ios absolute | tail -n 1)"
cli="$(node -p "require.resolve('@expo/cli', { paths: [require.resolve('expo/package.json')] })")"
hermesc="$(RN_DIR="$rn_dir" node -p "require('path').join(require.resolve('hermes-compiler/package.json', {paths: [process.env.RN_DIR]}).replace(/package.json\$/, ''), 'hermesc', 'osx-bin', 'hermesc')")"
node "$cli" export:embed --entry-file "$entry" --platform ios --dev false --reset-cache \
  --bundle-output "$out/main.js" --assets-dest "$out/assets" --minify false
"$hermesc" -emit-binary -max-diagnostic-width=80 -O -out "$out/main.jsbundle" "$out/main.js"
ls -la "$out/main.js" "$out/main.jsbundle"
shasum -a 256 "$out/main.jsbundle" | tee "$out/main.jsbundle.sha256"

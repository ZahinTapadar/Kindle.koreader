#!/usr/bin/env bash
set -euo pipefail

ADB="${ADB:-$(command -v adb || echo /opt/homebrew/bin/adb)}"
BOOX_KO="${1:-/sdcard/koreader}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if ! "$ADB" get-state >/dev/null 2>&1; then
  echo "No Android/Boox device detected via ADB."
  exit 1
fi

echo "Syncing plugins to $BOOX_KO/plugins via ADB..."
"$ADB" shell "mkdir -p '$BOOX_KO/plugins'"
for plugin in "$REPO_ROOT"/plugins/*.koplugin; do
  name="$(basename "$plugin")"
  echo " -> $name"
  "$ADB" shell "rm -rf '$BOOX_KO/plugins/$name'"
  "$ADB" push "$plugin" "$BOOX_KO/plugins/$name" >/dev/null
done

echo "Done! Restart KOReader on your Boox."

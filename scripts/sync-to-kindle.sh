#!/usr/bin/env bash
set -euo pipefail

KINDLE_KO="${1:-/Volumes/Kindle/koreader}"
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [[ ! -d "$KINDLE_KO" ]]; then
  echo "Kindle KOReader directory not found at: $KINDLE_KO"
  echo "Connect your Kindle via USB and try again."
  exit 1
fi

echo "Syncing plugins to $KINDLE_KO/plugins..."
for plugin in "$REPO_ROOT"/plugins/*.koplugin; do
  name="$(basename "$plugin")"
  rsync -av --delete --exclude='.git' --exclude='._*' --exclude='.DS_Store' --exclude='hardcover_config.lua' --exclude='ranobe_credentials.lua' \
    "$plugin/" "$KINDLE_KO/plugins/$name/"
done

echo "Syncing configs and screensavers to $KINDLE_KO/settings..."
mkdir -p "$KINDLE_KO/settings/bookshelf/micromodules" "$KINDLE_KO/settings/bookshelf/ornaments" "$KINDLE_KO/settings/bookends_presets" "$KINDLE_KO/settings/screensavers" "$KINDLE_KO/settings/simpleui/sui_wallpapers" "$KINDLE_KO/settings/simpleui/sui_icons" "$KINDLE_KO/patches"
if [[ -f "$REPO_ROOT/configs/bookends/settings.lua" ]]; then
  cp "$REPO_ROOT/configs/bookends/settings.lua" "$KINDLE_KO/settings/bookends.lua"
fi
if [[ -d "$REPO_ROOT/configs/bookends/presets" ]]; then
  rsync -av --exclude='.DS_Store' --exclude='._*' "$REPO_ROOT/configs/bookends/presets/" "$KINDLE_KO/settings/bookends_presets/"
fi
cp "$REPO_ROOT/configs/bookshelf/settings.lua" "$KINDLE_KO/settings/bookshelf/settings.lua"
if [[ -d "$REPO_ROOT/configs/bookshelf/micromodules" ]]; then
  rsync -av --exclude='.DS_Store' --exclude='._*' "$REPO_ROOT/configs/bookshelf/micromodules/" "$KINDLE_KO/settings/bookshelf/micromodules/"
fi
if [[ -d "$REPO_ROOT/configs/bookshelf/ornaments" ]]; then
  rsync -av --exclude='.DS_Store' --exclude='._*' "$REPO_ROOT/configs/bookshelf/ornaments/" "$KINDLE_KO/settings/bookshelf/ornaments/"
fi
cp "$REPO_ROOT/configs/simpleui/sui_settings.lua" "$KINDLE_KO/settings/simpleui/sui_settings.lua"
if [[ -d "$REPO_ROOT/configs/simpleui/sui_icons" ]]; then
  rsync -av --exclude='.DS_Store' --exclude='._*' "$REPO_ROOT/configs/simpleui/sui_icons/" "$KINDLE_KO/settings/simpleui/sui_icons/"
fi
if [[ -d "$REPO_ROOT/configs/simpleui/sui_wallpapers" ]]; then
  rsync -av --delete --exclude='.DS_Store' --exclude='._*' "$REPO_ROOT/configs/simpleui/sui_wallpapers/" "$KINDLE_KO/settings/simpleui/sui_wallpapers/"
fi
if [[ -d "$REPO_ROOT/configs/simpleui/plugin_patches" && -d "$KINDLE_KO/plugins/simpleui.koplugin" ]]; then
  rsync -av --exclude='.DS_Store' --exclude='._*' "$REPO_ROOT/configs/simpleui/plugin_patches/" "$KINDLE_KO/plugins/simpleui.koplugin/"
fi
if [[ -d "$REPO_ROOT/configs/koreader/patches" ]]; then
  rsync -av --exclude='.DS_Store' --exclude='._*' "$REPO_ROOT/configs/koreader/patches/" "$KINDLE_KO/patches/"
fi
if [[ -d "$REPO_ROOT/assets/screensavers" ]]; then
  rsync -av --delete --exclude='.DS_Store' --exclude='._*' "$REPO_ROOT/assets/screensavers/" "$KINDLE_KO/settings/screensavers/"
fi
if [[ -f "$REPO_ROOT/configs/rakuyomi/settings.json" && -d "$KINDLE_KO/rakuyomi" ]]; then
  cp "$REPO_ROOT/configs/rakuyomi/settings.json" "$KINDLE_KO/rakuyomi/settings.json"
fi

if command -v dot_clean >/dev/null 2>&1; then
  dot_clean "$KINDLE_KO/plugins" "$KINDLE_KO/settings/bookshelf" "$KINDLE_KO/settings/screensavers" "$KINDLE_KO/settings/simpleui" "$KINDLE_KO/patches" "$KINDLE_KO/rakuyomi" || true
fi

echo "Done! Safely eject your Kindle and restart KOReader."

# Kindle KOReader Modular Setup

A modular, version-controlled setup for **KOReader** on Kindle, including custom web-novel reader plugins, third-party plugin compatibility fixes, UI configurations, and a one-command USB sync script.

## Repository Structure

```
.
├── plugins/
│   ├── cyrisia.koplugin/      # Custom Cyrisia.com browser, EPUB compiler & reader
│   ├── lightnovel.koplugin/   # Custom LightNovel.to browser, EPUB compiler & reader
│   ├── weebcentral.koplugin/  # Custom WeebCentral.com Manga & Manhwa discovery/CBZ reader
│   ├── wetriedtls.koplugin/   # Custom WeTriedTLS.com novel reader & EPUB compiler
│   ├── annas.koplugin/        # Anna's Archive plugin (namespaced to `annas_zlibrary` to coexist with zlibrary.koplugin)
│   └── zlibrary.koplugin/     # Official Z-Library plugin (v1.0.65)
├── configs/
│   ├── bookshelf/settings.lua # Bookshelf plain theme + Fullscreen Stats Modules dashboard
│   ├── rakuyomi/settings.json # Rakuyomi cover grid view (`library_view_mode` & `search_view_mode`) + sources
│   └── simpleui/sui_settings.lua # Simple UI modern framed dock, card frames, & Stats tab
├── assets/
│   └── screensavers/          # E-ink lockscreen wallpapers + alpha-transparent PNG overlays
└── scripts/
    ├── sync-to-kindle.sh      # Sync plugins, configs & screensavers to /Volumes/Kindle/koreader
    └── sync-to-boox.sh        # Sync plugins to Android/Boox /sdcard/koreader via ADB
```

## Plugins

- **[`cyrisia.koplugin`](plugins/cyrisia.koplugin/README.md)** — Browse and search `cyrisia.com`, view book covers in **Cover View** or **List View** (with non-blocking 1-per-tick background cover loading), save **Favorites**, track **Previously Downloaded**, compile entire web-novel series into `.epub` with embedded cover + TOC + OPF metadata, and add series to KOReader Collections.
- **[`lightnovel.koplugin`](plugins/lightnovel.koplugin/README.md)** — Browse and search `lightnovel.to`, view covers in **Cover View** or **List View** (non-blocking 1-per-tick fetching), save **Favorites**, download **Next 20 Chapters** or **Entire Series as EPUB** with embedded cover + JSON-LD metadata, and add to KOReader Collections.
- **[`weebcentral.koplugin`](plugins/weebcentral.koplugin/README.md)** — Storefront for **Manga & Manhwa** from `weebcentral.com` with **Popular Manga**, **Trending Manhwa & Webtoons**, **Latest Hot Updates**, **Top All-Time**, **Search** with covers, rich **Series Details** dialog, single/batch/**25-chapter Volume CBZ** downloads (`ComicInfo.xml` embedded), **Favorites**, **Previously Downloaded**, and KOReader Collections.
- **[`wetriedtls.koplugin`](plugins/wetriedtls.koplugin/README.md)** — Read web novels from `wetriedtls.com` (pre-loaded with *The Forgotten Curse Knight*), download single chapters, **Next 20 Missing Chapters**, or **Entire Series as EPUB with Cover & Metadata**.
- **[`annas.koplugin`](plugins/annas.koplugin/README.md)** — Anna's Archive KOReader plugin, patched so its internal Lua modules use `annas_zlibrary.*` instead of `zlibrary.*`, preventing `package.loaded` collisions with `zlibrary.koplugin`.
- **[`zlibrary.koplugin`](plugins/zlibrary.koplugin/README.md)** — Official Z-Library KOReader plugin (`v1.0.65`) with search, Recommended (Personally recommended), Most Popular, and OTA updates.

## UI Configurations & Screensavers

- **Simple UI (`configs/simpleui/sui_settings.lua`)**:
  - Transparent top bar (right-aligned **Wi-Fi** + **Battery**) and borderless `"bare"` transparent bottom bar with custom **Cat** SVG icons (`configs/simpleui/sui_icons/packs/Cat/`): **Library**, **Home**, **Settings**, and **Power**.
  - Centered minimal Home layout: large **Clock + Date**, centered **Quote of the Day**, and cardless **Currently Reading** with cover, **Title**, **Author**, 4-line **Synopsis** (`configs/simpleui/plugin_patches/`), inline `%` progress bar (`with_pct`), and compact stats (`days · time read · time left`).
  - Wallpaper lightening tuned (`40%`) over `sui_05_misty_cat.jpg` (plus 7 additional wallpapers synced to `assets/screensavers/`).
- **Transparent Overlay & Screensavers (`assets/screensavers/`)**:
  - Includes alpha-transparent PNG cutouts (`transparent.png`, `transparent2.png`, `transparent3.png`, `transparent4.png`) paired with `screensaver_img_background = "none"` in `settings.reader.lua` so the overlay floats over your current page or Simple UI screen.
- **Rakuyomi (`configs/rakuyomi/settings.json`)**:
  - Enables `"library_view_mode": "grid"` and `"search_view_mode": "grid"` so manga search/library results show cover thumbnails.
- **Bookshelf (`configs/bookshelf/settings.lua`)**:
  - Minimal `"plain"` theme across shelf tabs.
  - Fullscreen Modules Dashboard (`analogue_clock`, `reading_stats`, `reading_streak`, `reading_goal`) accessible from the top-bar Modules icon, plus **Reading calendar** in the Start Menu.

## Syncing to Devices

### Kindle (USB)
1. Connect your Kindle via USB (mounted at `/Volumes/Kindle`).
2. Run `./scripts/sync-to-kindle.sh`.
3. Safely eject your Kindle and restart KOReader.

### Onyx Boox / Android (ADB)
1. Connect your Boox via USB with USB Debugging enabled.
2. Run `./scripts/sync-to-boox.sh`.
3. Restart KOReader on your Boox.

# Project Rules & Shared Kindle Environment Context

Both **Antigravity IDE** (Visual Designer / Frontend Architect) and **Claude Code CLI** (Lead Engineer / Code Reviewer) must read this file before modifying any code or configuration.

---

## 1. Target Hardware & Environment

- **Primary Device**: Amazon **Kindle Paperwhite 3 (PW3)** — `1072 × 1448` e-ink display (~`300 DPI`), `16`-level monochrome grayscale (`0.0` black → `1.0` white), constrained RAM and CPU, mounted over USB on macOS at `/Volumes/Kindle`.
- **Secondary Device**: **Onyx Boox / Android KOReader** — synced over ADB (`scripts/sync-to-boox.sh` → `/sdcard/koreader`).
- **Runtime**: **KOReader** (LuaJIT + C FFI `Blitbuffer` + MuPDF/SQLite3). Note that `luac`/`luajit` is not installed natively on the macOS host; validate Lua syntax, bracket balance, gettext shadowing, and SQLite queries carefully before deploying.
- **USB Sync Workflow**: Local edits in this repository sync to `/Volumes/Kindle/koreader` via `./scripts/sync-to-kindle.sh`.

---

## 2. Repository Map

- **Custom & Patched Plugins (`plugins/*.koplugin/`)**:
  - `cyrisia.koplugin/` — Cyrisia.com novel browser (Cover/List views), EPUB compiler, Favorites & Collections.
  - `lightnovel.koplugin/` — LightNovel.to browser, EPUB compiler (`Next 20` / full series), Cover/List views.
  - `weebcentral.koplugin/` — WeebCentral.com Manga & Manhwa discovery/search + 25-chapter Volume CBZ builder (`ComicInfo.xml`).
  - `wetriedtls.koplugin/` — WeTriedTLS.com web-novel browser & EPUB compiler.
  - `annas.koplugin/` — Anna's Archive client namespaced under `annas_zlibrary.*` so it coexists cleanly with `zlibrary.koplugin/`.
  - `zlibrary.koplugin/` — Official Z-Library KOReader plugin.
- **UI Configurations & Core Patches (`configs/`)**:
  - `configs/simpleui/sui_settings.lua` — Simple UI configuration (transparent bars, Cat bottom dock + `stats_calendar` Quick Settings slot, centered Home screen over `sui_05_misty_cat.jpg`).
  - `configs/simpleui/sui_icons/packs/Cat/` — Monochrome `#000000` silhouette Cat SVG icons (`48 × 48` viewBox).
  - `configs/simpleui/plugin_patches/` — Upstream-compatible overrides synced over `simpleui.koplugin/` (`sui_homescreen.lua`, `sui_stats_windows.lua`, `desktop_modules/module_currently.lua`, `desktop_modules/module_books_shared.lua`).
  - `configs/bookshelf/settings.lua` — Bookshelf `"plain"` theme + 2-page Fullscreen Modules grid (`6` cols × `7` rows).
  - `configs/bookshelf/micromodules/` — Custom drop-in Bookshelf micro-modules (`artistic_clock.lua`, `roman_clock.lua`, `weekly_chart.lua`, `reading_heatmap.lua`, `hourly_rhythm.lua`).
  - `configs/rakuyomi/settings.json` — Rakuyomi grid view + curated manga/manhwa sources.
- **Wallpapers & Overlays (`assets/screensavers/`)**: Static e-ink wallpapers (`sui_*.jpg`) and alpha-transparent PNG lockscreen overlays (`transparent*.png`).

---

## 3. Hard E-Ink & KOReader Coding Standards

1. **Grayscale Contrast Over Gradients**: Never rely on smooth CSS/UI gradients, semi-transparent shadows, or animated transitions—they cause ghosting and sluggish repaints on 16-level e-ink. Use crisp solid stops (`Blitbuffer.COLOR_BLACK`, `Blitbuffer.gray(0.28 / 0.48 / 0.72 / 0.88 / 0.94)`, `Blitbuffer.COLOR_WHITE`) and explicit `1–2px` borders.
2. **`FrameContainer` Safety Invariant**: Never construct `FrameContainer:new{ ... }` without a non-nil child widget (`[1]`), because `FrameContainer:getSize()` dereferences `self[1]`. Use a sized `LineWidget`, `CenterContainer`, or `VerticalSpan` child.
3. **Never Shadow Gettext `_`**: Always use `_ = require("...").translate` (or `gettext`) cleanly, and write loop throwaway indices as `for _i,`—**never** `for _,`—so localization never silently breaks inside a loop.
4. **Proportional Layout Sizing**: Scale dimensions with `Screen:scaleBySize(...)` and cap compound pages against `avail_h` so modal dialogs never clip on either `1072 × 1448` (`PW3`) or compact `600 × 800` screens. Truncate variable titles cleanly using `max_width`.
5. **SQLite & Main-Thread Discipline**:
   - Cache stats queries (`_ri_cache` in Simple UI; `CACHE_TTL = 30` in Bookshelf micro-modules) and always close prepared statements/connections.
   - Anchor date arithmetic at local **noon** (`midnight + 43200 + offset * 86400`) when stepping days to avoid DST boundary skips.
   - Never run blocking HTTP/disk I/O inside `Menu` row build callbacks; keep image fetching staggered (`UIManager:nextTick` 1-per-tick).
6. **FAT32 / macOS USB Hygiene**: Keep `/Volumes/Kindle/koreader` free of AppleDouble `._*` and `.DS_Store` files. Bookshelf and KOReader `dofile()` directory scanners will fail on `._*.lua` files. `scripts/sync-to-kindle.sh` runs `dot_clean`, and manual edits on Kindle must always follow with `dot_clean -m` + `find ... -name '._*' -delete`.
7. **Git & Workspace Hygiene**: Commit modularly after each agent turn (`git commit -m "..."`). Do not commit credentials or cover caches covered by `.gitignore`.

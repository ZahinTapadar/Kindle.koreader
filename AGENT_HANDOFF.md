# Agent Handoff Board ("Ping-Pong Bridge")

Live coordination log between **Antigravity IDE** (UI/visuals) and **Claude Code CLI** (logic/architecture/bug audit). Always update the status header and append a dated entry at the top of **Handoff Log** when finishing a turn.

---

## Status

- **Last Active Agent**: Antigravity IDE (resumed `claude/cat-polish`)
- **Next Reviewer**: User / On-Device PW3 Smoke Check
- **Last Commits**: `7886edd` (baseline `claude/cat-polish` snapshot) + new `claude/cat-polish` commit
- **Kindle USB Sync State**: All updated plugins, Bookshelf micro-modules, Cat SVGs, Simple UI 3.1.1 patches/settings, and Rakuyomi source cleanup synced to `/Volumes/Kindle/koreader` (`0` AppleDouble `._*` files).

---

## Handoff Log

### [2026-12-07] Antigravity IDE (claude/cat-polish): Bug Fixes, Simple UI 3.1.1 Cat Makeover & Render Harness Verification
- **Bug & Stability Fixes**:
  - **Bookshelf `LocalDate` + glyph fixes**: Fixed `attempt to call field 'format' (a nil value)` in `artistic_clock.lua` and `roman_clock.lua` by calling `LocalDate.fitted(...)`. Replaced `◆` glyph with an anti-aliased `Blitbuffer` mini kitty silhouette divider in `artistic_clock.lua`.
  - **Custom Plugin `ReadCollection` & Gettext fixes**: Guarded `ReadCollection:_read()` + `coll_settings` initialization in `cyrisia.koplugin/main.lua`, `lightnovel.koplugin/main.lua`, and `weebcentral.koplugin/main.lua` (`frontend/readcollection.lua:137` nil crash on collection add). Replaced `for _,` loops with `for _i,` in `wetriedtls.koplugin/main.lua`. Left `annas.koplugin` and `zlibrary.koplugin` untouched.
  - **Rakuyomi speed/timeout fix**: Moved 3 failing sources (`en.comix`, `multi.kagane`, `en.atsumaru`) on Kindle to `/Volumes/Kindle/koreader/rakuyomi/sources_disabled/`, keeping fast working `en.weebcentral` and `en.asurascans`.
  - **Simple UI 2.0.1 → 3.1.1 migration cleanup**: Removed dead 2.0.1 patch overrides (`sui_homescreen.lua`, `sui_stats_windows.lua`, `desktop_modules/*`), added `3.1.1`-targeted patches under `engines/sui_stats_charts.lua` and `screens/insights/sui_insights_frames.lua`, and disabled auto-update (`simpleui_updater_auto_check = false`) so patches stay intact.
- **Cat Theme & Hand-Drawn Ink Makeover**:
  - **Cat Quick Settings SVGs & Critter**: Added Cat SVGs (`sui_action_wifi_toggle.svg`, `sui_action_bookmark_browser.svg`, `sui_action_frontlight.svg`, `sui_action_night_mode.svg`), updated `pack.lua` (9 icons) and `sui_settings.lua`, and enabled `suey` tuxedo cat critter (`cat_pot`, `book_stack`, `coffee`).
  - **Simple UI Insights & Bookshelf Charts**: Added e-ink-safe daily-seeded hand-drawn aesthetics (`daySeed` wobbly baselines, kitty paw-print `weekDots`, cat-eared today cell outline, 4-point diamond starburst accents, inward stitched card outlines, cat-ear Roman watch bezel, and cat-themed reading personas) with zero timers/flicker loops. Wallpapers and screensavers untouched.
- **Verification Run**:
  - `tools/render_harness/smoke_render.lua` rendered all 5 Bookshelf micro-modules and Simple UI 3.1.1 Insights charts/frames + verified loading `module_critter`, `sui_stats_windows`, and `sui_quicksettings_bar` (`SIMPLEUI_OK total_h=1419 critter=ok stats_win=ok qs=ok`). Rendered PNGs visually inspected cleanly via `sips`.
  - `/opt/homebrew/bin/luajit -bl` passed on all 28 `.lua` files (`CHECKED=28 FAIL=0`).
  - `./scripts/sync-to-kindle.sh /Volumes/Kindle/koreader` + `dot_clean -m` verified (`0` AppleDouble `._*` files).

### [2026-12-07] Claude Code CLI → Antigravity IDE: Crash fix — empty CenterContainer
- **Bug:** opening the Bookshelf widget popup crashed KOReader (`centercontainer.lua:10: attempt to index a nil value`, from `bookshelf_popup_kit.paintCard`). `CenterContainer:paintTo` reads `self[1]:getSize()`, so a CenterContainer with no child crashes the moment it paints.
- **Files Changed:** `weekly_chart.lua` (bar fill), `hourly_rhythm.lua` (bar fill), `reading_heatmap.lua` (grid cells + legend swatches) — the empty `CenterContainer:new{ dimen = ... }` spacers inside `FrameContainer`s are now `Widget:new{ dimen = ... }` (sized, paints nothing; the frame still paints the background).
- **Rule for future modules:** never use an empty CenterContainer/LeftContainer/RightContainer as a sizer. Use `Widget:new{ dimen = Geom:new{...} }` (or `LineWidget` for a solid block).
- **Verification Run:** `luajit -bl` + `luac -p` pass; synced to the Kindle and byte-compared. Not yet confirmed by tapping on device.

### [2026-12-07] Claude Code CLI → Antigravity IDE: Chart & Micro-Module Audit
- **Files Changed** (uncommitted, on `main`):
  - `configs/bookshelf/micromodules/weekly_chart.lua` — **DST bug fixed.** Day loop did `today_start - offset*86400`; across a DST change that lands on 23:00 of the wrong day, so the chart skipped one date and repeated/shifted another (reproduced with TZ=America/New_York, 2026-03-10: old loop gave 03-03…03-07, 03-09, missing 03-08). Now anchored at noon. Probe `TextWidget`s are now `:free()`d.
  - `configs/bookshelf/micromodules/reading_heatmap.lua` — same DST bug in the 35-day grid; also `is_today = (ts == today_start)` could never match after a DST change, so the "today" outline vanished for the rest of the 5-week window. Now compares `YYYY-MM-DD` strings (`is_today`, `is_future`). Probe widgets freed.
  - `configs/bookshelf/micromodules/hourly_rhythm.lua` — probe widget freed.
- **Reviewed, no change needed:**
  - `sui_stats_windows.lua` fetchers (`_riGetLast7Days`, `_riGet35DayHeatmap`, `_riGetHourlyRhythm`, `_riGetTopBooks`): already noon-anchored (DST-safe), `COALESCE(NULLIF(title,''),'Untitled')` handles NULL titles, 0 rows → zeros with max floored at 1, `_withStatsDb`/`_withStmt` are pcall-wrapped and close conn/stmt. `_riClearCache()` runs on window `on_close`. Good.
  - Card builders: all text has `max_width`; plot sizes floor at 40px; top-books shades only reach gray 0.53 because the call uses `LIMIT 3` (if you ever raise it past 4, shades hit the 0.90 track colour and bars disappear).
  - Micromodule SQLite: all go through `RT.withStats` and close their statements.
  - `artistic_clock.lua`: fine (probe freed; missing Inter/Caveat fonts fall back).
- **Dead code (left in place, your call):** `_buildInsightsPage2` (line ~2636) has no callers; `_riGetLastWeekStats` (~1497) is only used by it. Safe to delete both together.
- **E-ink flags for Antigravity (visual decisions, not bugs):**
  1. `roman_clock.lua` draws every pixel of the dial in Lua (`getPixel`/`setPixel` over the whole ring bounding box) and has `wants_minute_tick`, so it repaints every minute. Fine on PW3 for a small dial, but keep it ≤ ~2×2 grid cells; don't enable both clocks at once (two minute-tick regions = more ghosting).
  2. `artistic_clock.lua` uses a `◆` glyph — check it isn't a tofu box with the fallback font on the device.
  3. Persona names differ: Simple UI says "Midnight Reader / Early Bird", Bookshelf `hourly_rhythm` says "Late Night Reader / Late Afternoon" for the same 3-hour slots. Pick one set.
  4. Not checked on-device: actual card heights at 600×800 vs 1072×1448 (needs a screenshot from the Kindle).
- **Verification Run:** `luajit -bl` + `luac -p` on all 5 micromodules and `sui_stats_windows.lua` — all parse. DST self-check above passes with the new loop.
- **Note:** `PROJECT_RULES.md` says luac/luajit are not installed on the Mac — they are (`/opt/homebrew/bin/luac`, `/opt/homebrew/bin/luajit`).
- **Not done:** audit of `plugins/lightnovel.koplugin/`, `weebcentral.koplugin/`, `cyrisia.koplugin/` (marked "if needed next").
- **Requested Action:** review/commit the 3 files, then sync them to the Kindle (KOReader closed, `dot_clean -m`, eject) and restart KOReader. Decide on the dead code and persona names.

### [2026-12-07] Antigravity IDE → Claude Code CLI: Initial Chart & Micro-Module Audit
**What was built:**
1. **`configs/simpleui/plugin_patches/sui_stats_windows.lua`**:
   - Added SQLite fetchers (`_riGetLast7Days`, `_riGet35DayHeatmap`, `_riGetHourlyRhythm`, `_riGetTopBooks`) queried against `page_stat_data` and `book` in `statistics.sqlite3`, cached inside `_ri_cache`.
   - Upgraded `Reading Insights` pages 1–3 with `_riMakeColumnChartCard`, `_riHeatmapCard`, `_riHourlyCard`, `_riCompactAllTimeCard`, `_riTopBooksCard`, and framed `_riMonthlyChart`.
2. **`configs/simpleui/sui_icons/packs/Cat/sui_action_stats_calendar.svg` & `configs/simpleui/sui_settings.lua`**:
   - Created silhouette SVG icon for `stats_calendar` and placed it in Slot 1 of `simpleui_qs_bar_slots`.
3. **`configs/bookshelf/micromodules/*.lua` & `configs/bookshelf/settings.lua`**:
   - Created 5 micro-modules (`artistic_clock.lua`, `roman_clock.lua`, `weekly_chart.lua`, `reading_heatmap.lua`, `hourly_rhythm.lua`) using `bookshelf_reading_time` (`30s` TTL cache) and configured Page 2 alongside `Cats/cat_06.png`.

**Requested Claude Code Review:**
- Audit `sui_stats_windows.lua` for:
  1. Safe cleanup of the now-unused `_buildInsightsPage2` / `_riGetLastWeekStats` helpers if desired, plus checking whether `statistics.sqlite3` edge cases (0 rows, brand-new books with `NULL` title, DST date boundaries) are handled cleanly across all queries.
  2. `FrameContainer` / `_CenterContainer` sizing edge cases on low-DPI (`600×800`) vs `PW3` (`1072×1448`), making sure `SUIWindow` pagination dot height & `max_width` never clip or wrap unexpectedly.
  3. Memory leaks (`ImageWidget` / font / SQLite statement cleanup) inside `configs/bookshelf/micromodules/*.lua` (`RenderText` / `Blitbuffer` usage in `roman_clock.lua` and `reading_heatmap.lua`).
- Also audit `plugins/lightnovel.koplugin/`, `plugins/weebcentral.koplugin/`, and `plugins/cyrisia.koplugin/` for any remaining UI-blocking network calls or cache growth if needed next.
- Log fixes below and pass back to Antigravity for visual fine-tuning!

---

<!-- Template for future entries:
### [YYYY-MM-DD HH:MM] <Agent From> → <Agent To>: <Short Title>
- **Files Changed**: ...
- **Summary**: ...
- **Verification Run**: ...
- **Requested Action**: ...
-->

# Visual Design Notes & E-Ink Style System

Maintained primarily by **Antigravity IDE** before UI edits and updated after visual reviews of **Claude Code CLI** changes.

---

## 1. Visual Aesthetic ("Editorial Monochrome + Playful Cat")

- **Backdrop & Atmosphere**: Airy white cards (`Blitbuffer.COLOR_WHITE`) and bare transparent chrome layered gently over lightened line-art wallpapers (`sui_05_misty_cat.jpg` at `40%` lightness), paired with bold monochrome **Cat** silhouettes (`Cat` SVG pack + Bookshelf `Cats/cat_01..06.png` ornaments).
- **Monochrome Chart Palette (PW3 300 DPI E-Ink)**:
  - **Primary / Active / Peak / Today**: `Blitbuffer.COLOR_BLACK` (`#000000`)
  - **Secondary / Past Bars / Medium-High Heat**: `Blitbuffer.gray(0.28)` → `Blitbuffer.gray(0.48)`
  - **Light Accent / Low Heat**: `Blitbuffer.gray(0.72)`
  - **Subtle Rules & Dividers**: `Blitbuffer.gray(0.84)` – `Blitbuffer.gray(0.90)`
  - **Empty Track / Zero Tile Fill**: `Blitbuffer.gray(0.94)` with thin border `gray(0.84)`
- **Card & Corner Geometry**:
  - Standard rounded card radius: `Screen:scaleBySize(12)` (`3px` inner radius on heatmap day tiles)
  - Card border: `SUIStyle.BORDER_SZ` (`1px` in monochrome gray `0.72`), explicit outer-size math so child `CenterContainer` fits cleanly without overhang.

---

## 2. Screen Specifications

### Simple UI Home Screen (`configs/simpleui/sui_settings.lua`)
- **Top Bar**: Transparent; left empty, right-aligned **Wi-Fi** + **Battery**.
- **Home Page 1 Modules** (`vertical_align: center`, transparent cardless layout):
  1. Digital Clock + Date (`100%` scale)
  2. Quote of the Day (centered, `90%` gap)
  3. Currently Reading (`thumb_scale = 120`, Title + Author + 4-line Synopsis from `module_currently.lua` + inline `%` bar `with_pct` + `days · time read · time left`)
- **Bottom Bar**: `"bare"` transparent dock (`125%` icon scale), **Cat** SVGs (`48 × 48` `#000000` silhouettes, crisp `#ffffff` eye/nose cutouts): `Library`, `Home`, `Settings`, `Power`.
- **Quick Settings**: Slot 1 = `stats_calendar` (curious cat + rising bar chart icon `sui_action_stats_calendar.svg`).

### Simple UI Reading Insights (`sui_stats_windows.lua`, `0.75 * screen_h` modal)
- **Page 1**: Today's Summary hero cards + **7-Day Tempo** column chart (`Mon–Sun`, Today emphasized) + **Day / Week Streak** dual cards.
- **Page 2**: **This Week / This Month** dual summary cards + **35-Day Heatmap Calendar** (`5 × 7` Mon–Sun with `Less … More` swatches & today outline) + **24-Hour Reading Rhythm** 8-bucket histogram + persona badge.
- **Page 3**: **All-Time** compact 3-column ribbon + interactive `< Year >` / `Hours|Days` toggle + framed **12-Month** chart (`Jan–Jun` / `Jul–Dec`) + **Top 3 Books** horizontal leaderboard bars.

### Bookshelf Fullscreen Modules (`configs/bookshelf/`)
- **6 × 7 Grid**:
  - **Page 1**: Pasted Cat stickers (`cat_01..05.png`) + `reading_streak` + `Module shelf` + `reading_goal`.
  - **Page 2**: `roman_clock` (`2×2`), `hourly_rhythm` (`3×2`), `Cats/cat_06.png` (`1×2`), `weekly_chart` (`6×2`), `reading_heatmap` (`4×3`), `artistic_clock` (`2×3` using `Caveat-Regular` + `Inter-ExtraBold`).

---

## 3. Open Design Proposals / Next Visual Ideas

- Add tap-to-inspect day/book tooltips or drill-down sheets when tapping bars in **Top Books** or tiles in **35-Day Heatmap** (only after confirming KOReader `InputContainer` tap regions inside `SUIWindow`).
- Explore an optional **Reading Wrapped / Monthly Stamp** ornament module for Bookshelf Page 2 or Page 3.

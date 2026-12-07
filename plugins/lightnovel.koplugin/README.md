# LightNovel.to KOReader Plugin (`lightnovel.koplugin`)

Browse, search, download, and read light novels and web novels from [lightnovel.to](https://lightnovel.to/) directly inside KOReader.

## Features

- **Cover View & List View**: Non-blocking background WebP cover loading (`cover_menu.lua`) with instant page turns and a Cover/List toggle.
- **Search & Browse**:
  - **Search Novels** via `lightnovel.to/novels?q=...`
  - **Browse Popular / Home** from `lightnovel.to/`
- **Favorites & Previously Downloaded**:
  - Save/remove any novel to **Favorites** (`★`).
  - Tracks **Previously Downloaded** novels and remembers your last read novel and chapter (**Resume Last Novel** / **Continue Reading**).
- **Full-Series EPUB Export with Cover & Metadata**:
  - Compiles all chapters into `/mnt/us/documents/LightNovel/<Title>.epub` with embedded cover image, table of contents, author, description, genres, and series metadata (`epub_builder.lua`).
- **Batch & Single Chapter Downloads**:
  - Read any chapter immediately or use **Download Next 20 Missing Chapters**.
- **KOReader Collections Integration**:
  - Adds compiled EPUBs/chapters to a KOReader Collection (`ReadCollection`) named after the novel.

## Usage

1. Open KOReader's **Search** menu → **LightNovel.to** (or bind the `LightNovel.to` Dispatcher action to a gesture).
2. Use **Search Novels**, **Browse Popular**, **Favorites**, or **Previously Downloaded**.
3. Open a novel to read chapters, download the next 20, or build a full-series `.epub` with cover and metadata.

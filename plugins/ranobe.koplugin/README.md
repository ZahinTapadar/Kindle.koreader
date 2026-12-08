# Ranobe (`ranobe.koplugin`)

KOReader plugin for browsing, searching, and downloading official light novel EPUB volumes from [`https://staging.ranobe.app`](https://staging.ranobe.app).

## Features
- **Cover & List Views** with non-blocking async cover loading (`AsyncRunner` + `CoverMenu`).
- **Search & Paginated Catalog Browse** (sort by Newest Release, Recently Added, Title, Author; filter by Genre or Status).
- **Recently Updated & Continue Reading** directly from your Ranobe account.
- **Direct Streaming EPUB Downloads** (`/api/epub-file/<volumeId>`) directly to `<home_dir>/Ranobe/<Series>/` with ZIP validation, Collections integration, and automatic `BookMetadataChanged` + `FileManager` refresh.

## Setup (Session Cookie)
Because `staging.ranobe.app/auth` requires Cloudflare Turnstile during login:
1. Sign in at `https://staging.ranobe.app/auth` in a browser.
2. Copy the `__Secure-better-auth.session_token` cookie value.
3. Either:
   - Enter it inside KOReader under **Ranobe → Settings → Session Cookie**, **or**
   - Copy `ranobe_credentials.lua.example` to `ranobe_credentials.lua` (gitignored and excluded from sync `--delete`) and paste your `session_token` there.

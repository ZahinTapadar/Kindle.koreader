# InkShelf sources and extensions

Each `.lua` file is one source, like a Mihon extension or an LNReader
plugin. The ones in this folder are built in. Extensions live in
`koreader/settings/inkshelf/sources/`; a file there with the same `id`
replaces the built-in one. Files starting with `_` are skipped.

## Three ways to add a source

1. **From a repository (like Mihon):** Browse > Extensions > `+`, then
   paste a repository link. InkShelf lists what it offers; tap Install.
   ↻ checks every repository for updates.
2. **From a folder on the Kindle:** copy a repository folder (the `.lua`
   files plus `index.json`) to e.g. `/mnt/us/my-sources`, then add
   `/mnt/us/my-sources` as a repository. No Wi-Fi needed.
3. **By hand:** copy a `.lua` file into `koreader/settings/inkshelf/sources/`
   and reopen InkShelf.

Browse > Extensions also hides a source from Browse, opens its options,
removes it, and shows load errors.

## Writing a source

Start from `_template.lua`; it documents every function and the `ctx`
helpers. The short version:

| Field / function | Needed for | Returns |
|---|---|---|
| `id`, `name`, `kind` (`"manga"` or `"novel"`) | all | |
| `version` (number), `lang`, `description`, `site` | Extensions screen | |
| `popular(page, ctx)`, `latest(page, ctx)`, `search(query, page, ctx)` | browsing | `{ items = { {id, title, author, cover_url, url} }, has_next }` |
| `details(series, ctx)` | series page | series fields + `description`, `status`, `tags` |
| `chapters(series, ctx)` | all | `{ {id, num, vol, title, group, date, order, url} }` |
| `pages(chapter, series, ctx)` | manga | `{ {url, headers} }` (saved as CBZ) |
| `chapterContent(chapter, series, ctx)` | novels | HTML of the chapter body (saved as EPUB) |
| `chapterFile(chapter, series, ctx)` | novels sold as whole files | `{ url, ext = "epub" }` |

`id` may only use letters, digits, `-`, `_` and `.`, and must never change
(your library remembers series by it). Return `nil, "message"` on errors.

### The sandbox

Extensions run in a sandbox: plain Lua (`string`, `table`, `math`,
`os.time`/`os.date`, `bit`) plus `ctx`. There is no `require`, `io`,
`os.execute` or `loadstring`, `ctx.http` only reaches `http(s)` addresses
and can't write files, and `ctx.util` has only the text helpers. Rate
limits below 0.25 s are raised to 0.25 s. So an extension can read web
pages, but not your files or the rest of KOReader. Built-in sources are
loaded the same way in the tests, so anything they do works in an
extension.

## Making a repository

A repository is a folder with your `.lua` files and an `index.json`:

```json
{ "name": "My sources",
  "extensions": [
    { "id": "mysite", "name": "My Site", "kind": "novel", "lang": "en",
      "version": 2, "file": "mysite.lua",
      "sha256": "64 hex characters", "description": "One line about it" } ] }
```

Don't write the index by hand; on a computer with LuaJIT, run this from
the InkShelf download folder:

```
luajit tools/make_index.lua path/to/my-sources "My sources"
```

It test-loads every file in the sandbox and writes `index.json` with each
file's SHA-256. InkShelf refuses a file whose checksum doesn't match, or
whose `id` differs from the index. Bump `version` when you change a
source, rerun the tool, and InkShelf shows an Update button.

To share it, put the folder in a GitHub repository; the link to the
repository page works as the repository address (InkShelf reads
`index.json` from its raw files; for a subfolder use the folder's
`/tree/<branch>/<folder>` link). Any web server or a folder on the Kindle
works too.

Good manners: set `rate_limits` so you never hammer a site, prefer
official APIs, and only add sites whose content is legitimately free to
read. Only install repositories you trust.

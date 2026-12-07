#!/bin/sh
# Copy the KOReader frontend the harness runs against from the Kindle (read-only)
# into vendor/koreader. Run once while the Kindle is mounted; the harness never
# touches /Volumes/Kindle afterwards.
#   ./tools/render_harness/vendor.sh [/Volumes/Kindle/koreader]
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=${1:-/Volumes/Kindle/koreader}
DST="$HERE/vendor/koreader"
[ -f "$SRC/reader.lua" ] || { echo "vendor.sh: no KOReader at $SRC (mount the Kindle or pass a path)" >&2; exit 1; }
mkdir -p "$DST/plugins"
# ARM .so files cannot load on macOS; leave them out so require() fails cleanly.
RS="rsync -a --delete --exclude ._* --exclude .DS_Store --exclude *.so --exclude *.so.*"
for d in frontend ffi common fonts resources; do $RS "$SRC/$d/" "$DST/$d/"; done
for f in setupkoenv.lua datastorage.lua defaults.lua git-rev; do cp "$SRC/$f" "$DST/$f"; done
for p in bookshelf statistics simpleui; do
    $RS --exclude locale/ "$SRC/plugins/$p.koplugin/" "$DST/plugins/$p.koplugin/"
done
cat "$DST/git-rev" > "$HERE/vendor/VERSION"
echo "vendored KOReader $(cat "$DST/git-rev") into $DST"

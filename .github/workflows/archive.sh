#!/usr/bin/env bash
# Makes RIPTIDE's release archive, zig-out/archive/riptide-VERSION-x86_64-windows.zip
# (#402): riptide.exe built ReleaseSafe; the terminal's console host beside it
# in conpty/ (#522); the language servers it carries
# (.github/servers, pinned by version and SHA-256), installed beside it in
# packages/ by its own package job, which downloads each and checks its size
# and hash; and the licenses of all of it in licenses/. For CI on Windows
# (the job downloads through WinHTTP), for a release or by hand: it downloads the
# servers, so it is not run on a developer's machine.
set -euo pipefail
cd "$(dirname "$0")/../.."

# RIPTIDE_BUILT: the program is built already (CI signs it before this runs)
[ -n "${RIPTIDE_BUILT:-}" ] || zig build -Doptimize=ReleaseSafe
exe=zig-out/bin/riptide.exe
version="$("$exe" version | cut -d' ' -f2)"
name="riptide-$version-x86_64-windows"
stage="zig-out/archive/$name"
rm -rf zig-out/archive
mkdir -p "$stage/index"

# the pins, as a package index the job reads
"$exe" package check .github/servers
cp -R .github/servers "$stage/index/packages"
cp "$exe" "$stage/"
cp -R zig-out/bin/conpty "$stage/"
for server in .github/servers/*/; do
  "$exe" package install "$(basename "$server")" --local "$stage"
done
rm -rf "$stage/index" "$stage/downloads"
# the store as the window reads it
"$exe" package list --local "$stage"

# what is bundled, and under which license
mkdir -p "$stage/licenses"
cp LICENSE "$stage/licenses/riptide.txt"
cp licenses/*.txt "$stage/licenses/"
cp vendor/rstd/LICENSE "$stage/licenses/rstd.txt"
cat zig-out/bin/conpty/{license,notice}.txt > "$stage/licenses/conpty.txt"
cp vendor/rstd/vendor/zigwin32/LICENSE "$stage/licenses/zigwin32.txt"
cp "$stage"/packages/zls/*/LICENSE "$stage/licenses/zls.txt"
cp "$stage"/packages/clangd/*/clangd_*/LICENSE.TXT "$stage/licenses/clangd.txt"

# 7-Zip, which the Windows runners have, where it is not on PATH
command -v 7z > /dev/null || PATH="/c/Program Files/7-Zip:$PATH"
(cd zig-out/archive && 7z a -bso0 "$name.zip" "$name")
(cd zig-out/archive && find "$name" -maxdepth 4 -not -path "*/lib/*" | sort)
echo "zig-out/archive/$name.zip"

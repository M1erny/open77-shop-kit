#!/usr/bin/env bash
# =============================================================================
# Builds ncwe-headless (GPL-3.0) into world/ncwe-headless/out/ncwe-headless.
#
#   world/ncwe-headless/build.sh
#
# 1. clones NCWE-CE (https://github.com/Open2077/NCWE-CE) at the tested commit into ncwe-ce/
#    (NCWE_CE_URL=<url or local path> to clone from elsewhere; an existing ncwe-ce/ is reused);
# 2. applies oodle-kraken-linux.patch: the game's Oodle DLL is a Windows PE, so on Linux the
#    exporter uses WolvenKit's bundled Kraken library (libkraken.so) instead;
# 3. builds with the .NET 10 SDK (DOTNET=..., default `dotnet`, else ~/.dotnet/dotnet; no sudo:
#    https://dot.net/v1/dotnet-install.sh --channel 10.0 --install-dir ~/.dotnet);
# 4. links libdl.so next to the binary (AssimpNet asks for the old name; glibc 2.34+ ships libdl.so.2).
# =============================================================================
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMMIT="fc1c9a5f4f0d28c6af12d5a29169087966b39efb"     # NCWE-CE "Public release", tested 2026-12
URL="${NCWE_CE_URL:-https://github.com/Open2077/NCWE-CE.git}"
SRC="$HERE/ncwe-ce"
OUT="$HERE/out"
DOTNET="${DOTNET:-$(command -v dotnet || echo "$HOME/.dotnet/dotnet")}"
[ -x "$DOTNET" ] || { echo "no .NET SDK: set DOTNET=... or install .NET 10 (see the header of this script)"; exit 1; }

if [ ! -d "$SRC/.git" ]; then
  git clone --quiet "$URL" "$SRC"
fi
git -C "$SRC" -c advice.detachedHead=false checkout --quiet "$COMMIT"
if git -C "$SRC" apply --check "$HERE/oodle-kraken-linux.patch" 2>/dev/null; then
  git -C "$SRC" apply "$HERE/oodle-kraken-linux.patch"
  echo "patched: Kraken instead of the game's Oodle DLL"
elif git -C "$SRC" apply --reverse --check "$HERE/oodle-kraken-linux.patch" 2>/dev/null; then
  echo "patch already applied"
else
  echo "oodle-kraken-linux.patch does not apply to $SRC (another NCWE-CE commit?)"; exit 1
fi

DOTNET_CLI_TELEMETRY_OPTOUT=1 "$DOTNET" build "$HERE/NCWE.Headless.csproj" -c Release -o "$OUT" -nologo -v quiet -clp:ErrorsOnly
LIBDL="$(ldconfig -p 2>/dev/null | awk '/libdl\.so\.2 .*x86-64/ && !found {print $NF; found = 1}')"
[ -n "$LIBDL" ] && ln -sf "$LIBDL" "$OUT/libdl.so"
echo "built: $OUT/ncwe-headless"

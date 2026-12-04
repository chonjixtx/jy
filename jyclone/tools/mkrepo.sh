#!/usr/bin/env bash
# mkrepo.sh -- build a flat Sileo APT repo from .deb files (macOS / Linux).
#   ./mkrepo.sh <deb-dir> <out-dir> <base-url> [Origin] [Label]
set -euo pipefail

DEB_DIR="${1:-packages}"
OUT="${2:-repo}"
BASE="${3:-http://127.0.0.1:8080}"
ORIGIN="${4:-JY Gaming Hall}"
LABEL="${5:-JY Gaming Hall (clone source)}"

mkdir -p "$OUT/debs"
: > "$OUT/Packages"

sha256() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}
md5of() {
  if command -v md5sum >/dev/null 2>&1; then md5sum "$1" | cut -d' ' -f1
  else md5 -q "$1"; fi
}
sha1of() {
  if command -v sha1sum >/dev/null 2>&1; then sha1sum "$1" | cut -d' ' -f1
  else shasum -a 1 "$1" | cut -d' ' -f1; fi
}

count=0
for deb in "$DEB_DIR"/*.deb; do
  [ -e "$deb" ] || continue
  base=$(basename "$deb")
  cp -f "$deb" "$OUT/debs/$base"

  member=""
  for m in $(ar t "$deb"); do
    case "$m" in control.tar*) member="$m"; break;; esac
  done
  [ -n "$member" ] || { echo "skip $base: no control.tar"; continue; }
  ctl=$(ar p "$deb" "$member" | tar -xzO ./control 2>/dev/null || true)
  [ -n "$ctl" ] || { echo "skip $base: empty control"; continue; }

  size=$(wc -c < "$OUT/debs/$base" | tr -d ' ')
  {
    printf '%s\n' "$ctl"
    printf 'Filename: debs/%s\n' "$base"
    printf 'Size: %s\n' "$size"
    printf 'MD5sum: %s\n' "$(md5of "$OUT/debs/$base")"
    printf 'SHA1: %s\n' "$(sha1of "$OUT/debs/$base")"
    printf 'SHA256: %s\n' "$(sha256 "$OUT/debs/$base")"
    printf '\n'
  } >> "$OUT/Packages"
  count=$((count + 1))
  echo "entry: $base"
done

gzip -kf "$OUT/Packages"

{
  echo "Origin: $ORIGIN"
  echo "Label: $LABEL"
  echo "Suite: stable"
  echo "Version: 1.0"
  echo "Codename: ios"
  echo "Architectures: $(grep -h '^Architecture:' "$OUT/Packages" | awk '{print $2}' | sort -u | tr '\n' ' ')"
  echo "Components: main"
  echo "Description: $LABEL"
  echo "MD5Sum:"
  printf ' %s %s Packages\n' "$(md5of "$OUT/Packages")" "$(wc -c < "$OUT/Packages" | tr -d ' ')"
  printf ' %s %s Packages.gz\n' "$(md5of "$OUT/Packages.gz")" "$(wc -c < "$OUT/Packages.gz" | tr -d ' ')"
  echo "SHA256:"
  printf ' %s %s Packages\n' "$(sha256 "$OUT/Packages")" "$(wc -c < "$OUT/Packages" | tr -d ' ')"
  printf ' %s %s Packages.gz\n' "$(sha256 "$OUT/Packages.gz")" "$(wc -c < "$OUT/Packages.gz" | tr -d ' ')"
} > "$OUT/Release"

cat > "$OUT/index.html" <<HTML
<!doctype html><meta charset="utf-8"><title>$LABEL</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<body style="font-family:-apple-system;background:#0f0f14;color:#eee;text-align:center;padding:40px">
<h2>$LABEL</h2><p>rootless APT source</p>
<a style="display:block;max-width:320px;margin:12px auto;padding:14px;border-radius:12px;background:#f79cff;color:#111;text-decoration:none;font-weight:600"
   href="sileo://source/$BASE">Add to Sileo</a>
</body>
HTML

echo "repo: $OUT ($count packages)"

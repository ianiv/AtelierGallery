#!/bin/bash
# Copies the layer SVGs into the Icon Composer document and renders previews with Xcode's ictool.
# Usage: Design/Icon/render.sh [preview-dir]   (default: Design/Icon/Previews, which is git-ignored)
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
icon="$here/../../AtelierGallery/Resources/AppIcon.icon"
out="${1:-$here/Previews}"
ictool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"

mkdir -p "$icon/Assets" "$out/sizes"
cp "$here"/front.svg "$here"/middle.svg "$here"/back.svg "$icon/Assets/"

render() {
  "$ictool" "$icon" --export-image --output-file "$1" --platform iOS --rendition "$2" \
    --width "$3" --height "$3" --scale 1 >/dev/null
}

for rendition in Default Dark TintedLight TintedDark ClearLight ClearDark; do
  render "$out/AppIcon-$rendition-1024.png" "$rendition" 1024
  for size in 360 180 120 87 58; do
    render "$out/sizes/$rendition-$size.png" "$rendition" "$size"
  done
done

swift "$here/sheet.swift" "$out/sizes" "$out/AppIcon-sheet.png"
echo "Previews in $out"

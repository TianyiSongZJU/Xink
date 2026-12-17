#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
iconset="$PWD/build.noindex/Xink.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Assets/xink-cloud.png --out "$iconset/icon_${size}x${size}.png" >/dev/null
  retina=$((size * 2))
  sips -z "$retina" "$retina" Assets/xink-cloud.png --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o Assets/xink-cloud.icns
echo 'Created Assets/xink-cloud.icns'

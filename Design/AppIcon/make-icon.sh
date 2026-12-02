#!/bin/sh
# Draws the app icon.
#
#   Design/AppIcon/make-icon.sh
#       writes GoogleChatSwiftUI/AppIcon.icon from logo.swift (the shipping icon:
#       the Google Chat logo in Swiftcord's orange), checks it compiles, and
#       refreshes Design/AppIcon/preview.{png,jpg,webp} from what the system renders.
#
#   Design/AppIcon/make-icon.sh bubbles [composition] [palette]
#       the same, but from render.swift's original two-bubble design.
#
#   Design/AppIcon/make-icon.sh --baked [composition] [palette]
#       writes the old flat PNG ladder to Design/AppIcon/baked/ instead, for
#       anywhere the layered document cannot go.
#
# Compositions: dialogue, fan, hero.  Palettes: chat, even, teal.
set -e
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
bin=$(mktemp -d)/render

if [ "$1" = "--baked" ]; then
    swiftc -O "$here/render.swift" -o "$bin"
    shift
    mkdir -p "$here/baked"
    "$bin" "$here/baked" "${1:-dialogue}" "${2:-chat}"
    exit 0
fi

if [ "$1" = "bubbles" ]; then
    shift
    swiftc -O "$here/render.swift" -o "$bin"
    "$bin" "$root/GoogleChatSwiftUI" "${1:-dialogue}" "${2:-chat}" --icon
else
    swiftc -O "$here/logo.swift" -o "$bin"
    "$bin" "$root/GoogleChatSwiftUI"
fi

# Compile it the way Xcode will, both to catch a bad document early and to grab
# a preview of the system's own rendering rather than a mock-up of it.
work=$(mktemp -d)
mkdir -p "$work/out"
xcrun actool "$root/GoogleChatSwiftUI/AppIcon.icon" --compile "$work/out" \
    --platform macosx --minimum-deployment-target 26.0 --app-icon AppIcon \
    --output-partial-info-plist "$work/p.plist" > "$work/log" 2>&1
if [ ! -f "$work/out/AppIcon.icns" ]; then
    echo "actool rejected the icon document:" >&2
    grep -oE '<string>[^<]*</string>' "$work/log" | head -5 >&2
    exit 1
fi
iconutil -c iconset -o "$work/i.iconset" "$work/out/AppIcon.icns"
cp "$work/i.iconset/icon_128x128@2x.png" "$here/preview.png"

# The 1024px previews come from Icon Composer's own renderer, in the light
# appearance: a JPEG flattened onto white, and a WebP that keeps the alpha.
ictool="$(xcode-select -p)/../Applications/Icon Composer.app/Contents/Executables/ictool"
"$ictool" "$root/GoogleChatSwiftUI/AppIcon.icon" --export-image \
    --output-file "$work/large.png" --platform macOS --rendition Default \
    --width 1024 --height 1024 --scale 1 > /dev/null
sips -s format jpeg -s formatOptions 90 "$work/large.png" \
    --out "$here/preview.jpg" > /dev/null
if command -v cwebp > /dev/null; then
    cwebp -quiet -q 90 -alpha_q 100 "$work/large.png" -o "$here/preview.webp"
else
    echo "cwebp not found (brew install webp); preview.webp left as it was" >&2
fi
echo "wrote GoogleChatSwiftUI/AppIcon.icon and Design/AppIcon/preview.{png,jpg,webp}"

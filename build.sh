#!/bin/zsh
set -eu
cd -- "${0:A:h}"
app="Mac 升温提醒.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE.txt"
/usr/bin/xcrun clang -fobjc-arc -O2 -Wall -Wextra -Wno-unused-parameter \
    -framework AppKit -framework CoreGraphics -framework IOKit -framework QuartzCore \
    main.m -o "$app/Contents/MacOS/HeatMonitor"
/usr/bin/codesign --force --sign - "$app"

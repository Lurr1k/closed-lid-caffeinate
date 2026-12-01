#!/bin/sh
set -eu
umask 022
cd "$(dirname "$0")"
stage="$(/usr/bin/mktemp -d)"
trap '/bin/rm -rf "$stage"' EXIT
root="$stage/root"
app="$root/Applications/Closed Lid Caffeinate.app"
helper="$root/Library/PrivilegedHelperTools/local.closed-lid-caffeinate.sleep"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$root/Library/LaunchDaemons" "$(dirname "$helper")" build
cp packaging/Info.plist "$app/Contents/"
xcrun swift packaging/make-icon.swift assets/icon.svg "$stage/AppIcon.iconset"
iconutil -c icns "$stage/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
cp packaging/local.closed-lid-caffeinate.sleep.plist "$root/Library/LaunchDaemons/"
arch="$(uname -m)"
xcrun swiftc -O -target "$arch-apple-macosx13.0" Sources/Shared/*.swift Sources/App/*.swift \
    -o "$app/Contents/MacOS/Closed Lid Caffeinate"
xcrun swiftc -O -target "$arch-apple-macosx13.0" Sources/Shared/*.swift Sources/Helper/*.swift -o "$helper"
codesign --force --sign - "$app"
codesign --force --sign - "$helper"
pkgbuild --root "$root" --scripts packaging/scripts --ownership recommended \
    --identifier local.closed-lid-caffeinate.pkg --version 1.1 --install-location / \
    'build/Closed Lid Caffeinate.pkg'

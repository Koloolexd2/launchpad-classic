#!/bin/zsh
# Builds build/Launchpad.app for Intel and Apple silicon, signed for local use.
set -euo pipefail
cd "${0:A:h}"
rm -rf build && mkdir -p build/tmp build/Launchpad.app/Contents/{MacOS,Resources}
pids=()
for arch in x86_64 arm64; do
  swiftc -O -swift-version 5 -target $arch-apple-macosx26.0 Sources/*.swift -lsqlite3 -o build/tmp/$arch &
  pids+=($!)
done
for pid in $pids; do wait $pid; done
lipo -create build/tmp/x86_64 build/tmp/arm64 -output build/Launchpad.app/Contents/MacOS/Launchpad
swift Tools/makeicon.swift build/tmp/AppIcon.iconset
iconutil -c icns build/tmp/AppIcon.iconset -o build/Launchpad.app/Contents/Resources/AppIcon.icns
cp Info.plist build/Launchpad.app/Contents/
codesign --force --sign - build/Launchpad.app
rm -rf build/tmp
echo "Built $PWD/build/Launchpad.app"

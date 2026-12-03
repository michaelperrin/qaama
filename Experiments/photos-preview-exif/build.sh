#!/bin/sh
# Builds the probe as a small app bundle, sandboxed with Qaama's Photos entitlement, so that it asks
# for Photos access as the app does. The bundle lands in build/PhotosPreviewExifProbe.app.
set -eu

here="$(cd "$(dirname "$0")" && pwd)"
app="$here/build/PhotosPreviewExifProbe.app"

rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
swiftc -O -swift-version 6 -o "$app/Contents/MacOS/PhotosPreviewExifProbe" "$here/main.swift"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>fr.michaelperrin.qaama.experiments.photos-preview-exif</string>
	<key>CFBundleExecutable</key>
	<string>PhotosPreviewExifProbe</string>
	<key>CFBundleName</key>
	<string>PhotosPreviewExifProbe</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>LSUIElement</key>
	<true/>
	<key>NSPhotoLibraryUsageDescription</key>
	<string>Reads camera settings from what Photos keeps on this Mac, without downloading.</string>
</dict>
</plist>
PLIST

cat > "$here/build/probe.entitlements" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>com.apple.security.app-sandbox</key>
	<true/>
	<key>com.apple.security.personal-information.photos-library</key>
	<true/>
</dict>
</plist>
PLIST

codesign --force --sign - --entitlements "$here/build/probe.entitlements" "$app"
echo "$app/Contents/MacOS/PhotosPreviewExifProbe"

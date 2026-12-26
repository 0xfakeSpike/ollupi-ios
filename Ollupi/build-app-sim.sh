#!/bin/sh
# Builds Ollupi.app for the iOS Simulator (arm64) without xcodebuild.
#
# Why: xcodebuild cannot resolve the local Swift package in this
# environment (SwiftPM shells out to sandbox-exec, which is blocked
# here), so the bundle is assembled directly with swiftc, mirroring
# verify-ios.sh. The hand-written pbxproj is still the source of truth
# for Xcode; this script proves the sources build and run on a simulator.
set -e
cd "$(dirname "$0")"

# Use the Ollupi target's Release build settings for the simulator bundle.
SETTINGS=objects.A10000000000000000000007.buildSettings
VERSION=$(plutil -extract "$SETTINGS.MARKETING_VERSION" raw Ollupi.xcodeproj/project.pbxproj)
BUILD=$(plutil -extract "$SETTINGS.CURRENT_PROJECT_VERSION" raw Ollupi.xcodeproj/project.pbxproj)

TC=/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin
SC=$TC/swiftc
SD=/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator27.2.sdk
# swift-plugin-server is broken in this Xcode install ("malformed
# response"), so macro plugins are loaded in-process instead. The
# iPhoneSimulator platform has no host plugins dir; the iPhoneOS one
# carries the same host-side macro dylibs.
PLAT_PLUGINS=/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/usr/lib/swift/host/plugins
MACROS=(-load-plugin-library "$PLAT_PLUGINS/libSwiftUIMacros.dylib"
        -load-plugin-library "$TC/../lib/swift/host/plugins/libObservationMacros.dylib")
TARGET=arm64-apple-ios27.0-simulator
TD=$PWD/.build/tmp
MC=$PWD/.build/mc
OUT=$PWD/.build/ios-sim
APP=$PWD/.build/Ollupi.app
mkdir -p "$TD" "$MC" "$OUT" "$APP"

SRCS=$(find ../OllupiProtocol/Sources/OllupiProtocol -name '*.swift' | sort)

echo "== protocol module (simulator) =="
TMPDIR=$TD "$SC" -sdk "$SD" -target "$TARGET" -module-cache-path "$MC" \
  -module-name OllupiProtocol -parse-as-library \
  -emit-module -emit-module-path "$OUT/OllupiProtocol.swiftmodule" \
  -Xlinker -install_name -Xlinker @rpath/libOllupiProtocol.dylib \
  -emit-library -o "$OUT/libOllupiProtocol.dylib" $SRCS

echo "== app binary =="
TMPDIR=$TD "$SC" -sdk "$SD" -target "$TARGET" -module-cache-path "$MC" \
  "${MACROS[@]}" -parse-as-library \
  -I "$OUT" -L "$OUT" -lOllupiProtocol \
  -Xlinker -rpath -Xlinker @executable_path \
  -o "$APP/Ollupi" Ollupi/*.swift

echo "== bundle =="
cp "$OUT/libOllupiProtocol.dylib" "$APP/"
cat > "$APP/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleExecutable</key>
	<string>Ollupi</string>
	<key>CFBundleIdentifier</key>
	<string>ai.ollupi.ios</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>Ollupi</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>$VERSION</string>
	<key>CFBundleVersion</key>
	<string>$BUILD</string>
	<key>MinimumOSVersion</key>
	<string>27.0</string>
	<key>UIDeviceFamily</key>
	<array>
		<integer>1</integer>
	</array>
</dict>
</plist>
PLIST

xcrun actool Ollupi/Assets.xcassets --compile "$APP" --platform iphonesimulator \
  --minimum-deployment-target 27.0 --target-device iphone --target-device ipad \
  --app-icon AppIcon --output-partial-info-plist "$OUT/assets.plist"
/usr/libexec/PlistBuddy -c "Merge '$OUT/assets.plist'" "$APP/Info.plist"
codesign --force --sign - "$APP/libOllupiProtocol.dylib"
codesign --force --sign - "$APP"
echo "BUILD OK: $APP"

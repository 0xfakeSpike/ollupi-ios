#!/bin/sh
# Typechecks the Ollupi app sources against the OllupiProtocol module
# compiled for iOS. Verification only — no app bundle is produced.
#
# Same constraints as OllupiProtocol/build.sh: sandbox blocks the default
# TMPDIR and clang module cache, so everything lives under .build/.
set -e
cd "$(dirname "$0")"

TC=/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin
SC=$TC/swiftc
SD=/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/SDKs/iPhoneOS27.2.sdk
# swift-plugin-server is broken in this Xcode install ("malformed
# response"), so macro plugins are loaded in-process instead.
PLAT_PLUGINS=/Applications/Xcode.app/Contents/Developer/Platforms/iPhoneOS.platform/Developer/usr/lib/swift/host/plugins
MACROS=(-load-plugin-library "$PLAT_PLUGINS/libSwiftUIMacros.dylib"
        -load-plugin-library "$TC/../lib/swift/host/plugins/libObservationMacros.dylib")
TARGET=arm64-apple-ios27.0
TD=$PWD/.build/tmp
MC=$PWD/.build/mc
OUT=$PWD/.build/ios
mkdir -p "$TD" "$MC" "$OUT"

SRCS=$(find ../OllupiProtocol/Sources/OllupiProtocol -name '*.swift' | sort)

echo "== protocol module (iOS) =="
TMPDIR=$TD "$SC" -sdk "$SD" -target "$TARGET" -module-cache-path "$MC" \
  -module-name OllupiProtocol -parse-as-library \
  -emit-module -emit-module-path "$OUT/OllupiProtocol.swiftmodule" \
  -emit-library -o "$OUT/libOllupiProtocol.dylib" $SRCS

echo "== app typecheck =="
TMPDIR=$TD "$SC" -sdk "$SD" -target "$TARGET" -module-cache-path "$MC" \
  -typecheck "${MACROS[@]}" -I "$OUT" Ollupi/*.swift

echo "TYPECHECK OK"
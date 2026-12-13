#!/bin/sh
# Builds the OllupiProtocol library (dylib + swiftmodule) and the
# swift-testing test executable, then runs the tests.
#
# Why plain swiftc instead of swift build / xcodebuild:
#   - the sandbox blocks the default TMPDIR and the clang module cache,
#     so everything goes through project-local .build/{tmp,mc,out};
#   - xcodebuild needs CoreSimulator.framework, which is not installed.
set -e
cd "$(dirname "$0")"

TC=/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin
SC=$TC/swiftc
SD=$(xcrun --sdk macosx --show-sdk-path)
P=$(xcrun --sdk macosx --show-sdk-platform-path)
FW=$P/Developer/Library/Frameworks
TD=$PWD/.build/tmp
MC=$PWD/.build/mc
OUT=$PWD/.build/out
mkdir -p "$TD" "$MC" "$OUT"

# --- library -------------------------------------------------------------
# Sources/OllupiProtocolCodegen (top-level main.swift) is deliberately
# excluded: only Sources/OllupiProtocol goes into the library.
SRCS=$(find Sources/OllupiProtocol -name '*.swift' | sort)
echo "== building library =="
TMPDIR=$TD "$SC" -sdk "$SD" -module-cache-path "$MC" \
  -module-name OllupiProtocol -parse-as-library -enable-testing \
  -emit-module -emit-module-path "$OUT/OllupiProtocol.swiftmodule" \
  -emit-library -o "$OUT/libOllupiProtocol.dylib" $SRCS

# --- tests -----------------------------------------------------------------
# swift-testing needs an entry point; SwiftPM synthesizes one, we inject it.
cat > "$TD/Runner.swift" <<'EOF'
import Foundation
import Testing

@main
struct OllupiProtocolTestsRunner {
    static func main() async {
        let code: Int32 = await Testing.__swiftPMEntryPoint()
        exit(code)
    }
}
EOF
TESTS=$(find Tests/OllupiProtocolTests -name '*.swift' | sort)
MACROS=$TC/../lib/swift/host/plugins/testing/libTestingMacros.dylib
echo "== building tests =="
TMPDIR=$TD "$SC" -sdk "$SD" -module-cache-path "$MC" \
  -module-name OllupiProtocolTests -parse-as-library \
  -load-plugin-library "$MACROS" \
  -I "$OUT" -L "$OUT" -lOllupiProtocol \
  -Xlinker -rpath -Xlinker "$OUT" \
  -F "$FW" -framework Testing -Xlinker -rpath -Xlinker "$FW" \
  -o "$OUT/OllupiProtocolTests" $TESTS "$TD/Runner.swift"

echo "== running tests =="
if "$OUT/OllupiProtocolTests"; then
  echo "TESTS OK"
else
  echo "TESTS FAILED"
  exit 1
fi
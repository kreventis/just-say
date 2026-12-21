#!/usr/bin/env bash
# Runs the unit tests. Uses `swift test` when SwiftPM works, otherwise swiftc directly.
cd "$(dirname "$0")/.."
source Scripts/_swiftc.sh

if swiftpm_works; then
  exec swift test "$@"
fi

echo "note: SwiftPM is unavailable here; building tests with swiftc directly." >&2
OUT=.build/manual/test
DEV="$TOOLCHAIN_DIR/Library/Developer"
[ -d "$DEV/Frameworks/Testing.framework" ] || DEV="$TOOLCHAIN_DIR/Platforms/MacOSX.platform/Developer/Library"

build_library JustSayCore "$OUT" -enable-testing -Onone -g

cat > "$OUT/TestRunner.swift" <<'SWIFT'
import Testing
@main struct TestRunner {
    static func main() async {
        let _: Never = await Testing.__swiftPMEntryPoint(passing: nil)
    }
}
SWIFT

swiftc "${SWIFT_FLAGS[@]}" -Onone -g \
  -I "$OUT" -L "$OUT" -lJustSayCore \
  -F "$DEV/Frameworks" \
  -plugin-path "$TOOLCHAIN_DIR/usr/lib/swift/host/plugins/testing" \
  -Xlinker -rpath -Xlinker "$DEV/Frameworks" \
  -Xlinker -rpath -Xlinker "$DEV/usr/lib" \
  Tests/JustSayCoreTests/*.swift "$OUT/TestRunner.swift" \
  -o "$OUT/JustSayCoreTests"

exec "$OUT/JustSayCoreTests" "$@"

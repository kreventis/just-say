# Shared helpers for building without SwiftPM, sourced by build.sh and test.sh.
#
# SwiftPM is the normal path (`swift build`, `swift test`, or opening Package.swift in Xcode).
# These helpers exist only for machines whose Command Line Tools ship a broken SwiftPM
# manifest library, which happens with some beta CLT installs. They compile the same
# modules with swiftc directly.

set -euo pipefail

TOOLCHAIN_DIR="$(xcode-select -p)"
ARCH="$(uname -m)"
TARGET="${ARCH}-apple-macos15.0"
SWIFT_FLAGS=(-swift-version 6 -target "$TARGET" -parse-as-library)

swiftpm_works() {
  swift package describe >/dev/null 2>&1
}

# build_library <Module> <out dir> [extra swiftc flags...]
build_library() {
  local module="$1" out="$2"; shift 2
  mkdir -p "$out"
  swiftc "${SWIFT_FLAGS[@]}" "$@" \
    -emit-library -static -module-name "$module" \
    -emit-module -emit-module-path "$out/$module.swiftmodule" \
    -I "$out" -L "$out" \
    Sources/"$module"/*.swift \
    -o "$out/lib$module.a"
}

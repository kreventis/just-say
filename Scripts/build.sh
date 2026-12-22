#!/usr/bin/env bash
# Builds the Just Say executables into .build/<config>/.
#   Scripts/build.sh            # debug
#   Scripts/build.sh release    # optimized
# Uses SwiftPM when it works, otherwise swiftc directly (see Scripts/_swiftc.sh).
cd "$(dirname "$0")/.."
source Scripts/_swiftc.sh

CONFIG="${1:-debug}"

if swiftpm_works; then
  swift build -c "$CONFIG" --product JustSay
  swift build -c "$CONFIG" --product justsay-probe
  swift build -c "$CONFIG" --product justsay-eval
  echo "$(swift build -c "$CONFIG" --show-bin-path)"
  exit 0
fi

echo "note: SwiftPM is unavailable here; building with swiftc directly." >&2
OUT=".build/manual/$CONFIG"
if [ "$CONFIG" = "release" ]; then OPT=(-O -whole-module-optimization); else OPT=(-Onone -g); fi

build_library JustSayCore "$OUT" "${OPT[@]}"
build_library JustSayAX "$OUT" "${OPT[@]}" -lJustSayCore
build_library JustSayVoice "$OUT" "${OPT[@]}"
build_library JustSayPlanner "$OUT" "${OPT[@]}" -lJustSayCore

swiftc "${SWIFT_FLAGS[@]}" "${OPT[@]}" -module-name JustSayApp \
  -I "$OUT" -L "$OUT" -lJustSayCore -lJustSayAX -lJustSayVoice -lJustSayPlanner \
  -framework Speech -framework AVFoundation -framework FoundationModels \
  Sources/JustSayApp/*.swift -o "$OUT/JustSay"

# The probe is a script-style main.swift, so it must not be parsed as a library.
swiftc -swift-version 6 -target "$TARGET" "${OPT[@]}" -module-name JustSayProbe \
  -I "$OUT" -L "$OUT" -lJustSayCore -lJustSayAX -lJustSayPlanner -framework FoundationModels \
  Sources/JustSayProbe/main.swift -o "$OUT/justsay-probe"

swiftc -swift-version 6 -target "$TARGET" "${OPT[@]}" -module-name JustSayEval \
  -I "$OUT" -L "$OUT" -lJustSayCore -lJustSayPlanner -framework FoundationModels \
  Sources/JustSayEval/main.swift -o "$OUT/justsay-eval"

echo "$OUT"

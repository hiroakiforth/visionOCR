#!/bin/bash
# visionOCR 4D プラグインのビルド (Xcode プロジェクト不要、Xcode のコマンドラインツールのみ使用)
#   ./build.sh                 → build/visionOCR.bundle (arm64 + x86_64 のユニバーサル)
#   ARCHS=arm64 ./build.sh     → Apple Silicon のみ
#   INSTALL_TO=/path/to/Project ./build.sh → <Project>/Plugins/ にコピー
set -euo pipefail
cd "$(dirname "$0")"

NAME=visionOCR
MIN_OS=13.0
ARCHS=${ARCHS:-"arm64 x86_64"}
SDK=$(xcrun --sdk macosx --show-sdk-path)
TOOLCHAIN_SWIFT_LIB="$(dirname "$(dirname "$(xcrun -f swiftc)")")/lib/swift/macosx"
OUT=build
BUNDLE="$OUT/$NAME.bundle"
API="4D Plugin API"

rm -rf "$OUT"; mkdir -p "$OUT/obj"
SWIFT_SRC=$(find Core src -name '*.swift' | sort)
FRAMEWORKS="-framework Foundation -framework CoreFoundation -framework CoreGraphics -framework CoreImage \
 -framework Vision -framework VisionKit -framework AppKit -framework PDFKit -framework ImageIO \
 -framework NaturalLanguage -framework CoreML"

BINS=()
for A in $ARCHS; do
  T="$A-apple-macos$MIN_OS"
  O="$OUT/obj/$A"; mkdir -p "$O"
  echo "== $A: 4D Plugin API (C)"
  xcrun clang -c -target "$T" -isysroot "$SDK" -O2 -fvisibility=hidden -Wno-multichar -Wno-error=int-conversion -I"$API" \
    "$API/4DPluginAPI.c" -o "$O/4DPluginAPI.o"
  echo "== $A: plugin (C++)"
  xcrun clang++ -c -target "$T" -isysroot "$SDK" -O2 -std=c++17 -fvisibility=hidden -I"$API" -Isrc \
    src/4DPlugin-visionOCR.cpp -o "$O/plugin.o"
  echo "== $A: Swift"
  # -wmo で 1 つのオブジェクトにまとめる。-parse-as-library: トップレベルコード無し
  xcrun swiftc -target "$T" -sdk "$SDK" -O -wmo -parse-as-library -module-name VisionOCRCore \
    -emit-object -o "$O/swift.o" $SWIFT_SRC
  echo "== $A: link"
  xcrun clang++ -bundle -target "$T" -isysroot "$SDK" \
    "$O/4DPluginAPI.o" "$O/plugin.o" "$O/swift.o" \
    -L"$SDK/usr/lib/swift" -L"$TOOLCHAIN_SWIFT_LIB" \
    -Xlinker -rpath -Xlinker /usr/lib/swift \
    $FRAMEWORKS -o "$O/$NAME"
  BINS+=("$O/$NAME")
done

mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
xcrun lipo -create "${BINS[@]}" -output "$BUNDLE/Contents/MacOS/$NAME"
cp Info.plist "$BUNDLE/Contents/Info.plist"
cp manifest.json "$BUNDLE/Contents/Resources/manifest.json"

# 4D が呼ぶ入口 (FourDPackex) が公開されているか確認
nm -gU "$BUNDLE/Contents/MacOS/$NAME" | grep -q FourDPackex || { echo "ERROR: FourDPackex is not exported"; exit 1; }

# 自分の Mac で使うだけならアドホック署名で足りる。配布するなら Developer ID 署名 + 公証が必要。
codesign --force --sign "${SIGN_ID:--}" --timestamp=none "$BUNDLE"
echo "built: $BUNDLE"; lipo -info "$BUNDLE/Contents/MacOS/$NAME"

if [ -n "${INSTALL_TO:-}" ]; then
  mkdir -p "$INSTALL_TO/Plugins"
  rm -rf "$INSTALL_TO/Plugins/$NAME.bundle"
  cp -R "$BUNDLE" "$INSTALL_TO/Plugins/"
  echo "installed: $INSTALL_TO/Plugins/$NAME.bundle"
fi

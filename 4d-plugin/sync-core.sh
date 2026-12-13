#!/bin/bash
# CLI (OCRFormCLI) の処理本体を Core/ にコピーし直す。CLI 側を直したら実行する。
#   ./sync-core.sh /path/to/OCRFormCLI
set -euo pipefail
SRC="${1:?OCRFormCLI のパスを指定}/Sources/visionOCR"
cd "$(dirname "$0")"
for f in Common/Geometry.swift Common/ImageInput.swift Common/Output.swift \
         OCR/OCREngine.swift OCR/OCRModels.swift OCR/OCROptions.swift OCR/OCROutput.swift OCR/OCRPipeline.swift \
         Faces/Faces.swift Vision/VisionObjects.swift; do
  mkdir -p "Core/$(dirname "$f")"; cp "$SRC/$f" "Core/$f"
done
echo "synced from $SRC"

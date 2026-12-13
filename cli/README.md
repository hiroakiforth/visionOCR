visionOCR — macOS Vision コマンド集 (サブコマンド版・第一版)
=============================================

Build (実行ファイル名: visionOCR):
  swift build -c release
  swift build -c release --show-bin-path

サブコマンド:
  visionOCR ocr      文字認識 (従来の visionOCR の全機能・全オプション)
  visionOCR faces        顔検出 (位置・向き・ランドマーク・撮影品質・切り出し)
  visionOCR objects      画像分類 + 注目領域 + 任意の Core ML モデル (--model)
  visionOCR barcode      バーコード / QR 読み取り
  visionOCR symbologies  barcode で指定できる種類の一覧

サブコマンドを省略すると ocr として動きます (従来の呼び出しはそのまま動く想定):
  visionOCR --input ./scan.jpg --out ./out.json --granularity full --deskew on \
    --keywords "氏名,住所,電話" --kv-labels "氏名,住所,電話" --kv-mode right-then-below

共通オプション (全サブコマンド):
  --input <path> または位置引数 <path>   画像 or PDF
  --out <path>                          省略 / - で標準出力
  --pdf-dpi <num>                       PDF のラスタライズ DPI (既定 220)

例:
  visionOCR faces  ./photo.jpg --crop-dir ./faces --crop-format png
  visionOCR objects ./photo.jpg --top 5 --saliency objectness
  visionOCR barcode ./label.pdf --symbologies qr,ean13
  visionOCR symbologies
  visionOCR <subcommand> --help

Notes:
- bbox は正規化座標 (0..1)、原点は左下 (Vision 座標系)。
- faces / objects / barcode の処理と JSON 形式は、各スレッドが Sources に入れた Faces.swift / VisionObjects.swift と同じ。

ソース構成 (Sources/visionOCR):
  VisionOCR.swift          ルートコマンド (@main)
  Common/                  画像・PDF 読み込み, JSON 出力, 座標型, 共通オプション
  OCR/                     旧 main.swift の OCR ロジック (中身は変更なし)
  Faces/                   Faces.swift (処理本体) + FacesCommand (オプション定義)
  Vision/                  VisionObjects.swift (objects/barcode 本体) + VisionCommands (オプション定義)

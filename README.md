# visionOCR

macOS 内蔵の Vision フレームワークを使った画像解析のコマンド集です。手書きを含む日本語の文字認識 (OCR)、顔検出、画像分類・注目領域、バーコード / QR 読み取りができます。

| フォルダ | 中身 |
|---|---|
| [`cli/`](cli/) | コマンドラインツール `visionOCR` (Swift Package) |
| [`4d-plugin/`](4d-plugin/) | 同じ機能を 4D のコマンドとして使える 4D プラグイン `visionOCR.bundle` |
| [`visionOCRLib/`](visionOCRLib/) | プラグインを使ったテスト用 4D アプリ (4D 20 R10 プロジェクト) |

## ダウンロード (ビルド済み)

[Releases](../../releases) にビルド済みのファイルがあります。

- `visionOCR-cli-macos-arm64.zip` : CLI 実行ファイル (Apple Silicon)
- `visionOCR-4DPlugin-macos-universal.zip` : 4D プラグイン (Apple Silicon / Intel)

ad-hoc 署名のみのため、ダウンロード後に Gatekeeper に止められた場合は `xattr -dr com.apple.quarantine <ファイル>` で隔離属性を外してください。

## 動作環境

- macOS 13 以降
- ソースからビルドする場合は Xcode (コマンドラインツール)
- 4D プラグイン / テストアプリ: 4D 20 R10 で動作確認

## CLI の使い方

```sh
cd cli
swift build -c release
.build/release/visionOCR ocr ./scan.jpg --granularity full --out ./out.json
.build/release/visionOCR faces ./photo.jpg
.build/release/visionOCR objects ./photo.jpg --top 5
.build/release/visionOCR barcode ./label.pdf --symbologies qr,ean13
```

詳しくは [cli/README.md](cli/README.md) を参照してください。

## 4D プラグイン

```sh
cd 4d-plugin
./build.sh        # build/visionOCR.bundle
```

できた `visionOCR.bundle` を 4D プロジェクトの `Plugins/` フォルダに入れます。コマンドと引数は [4d-plugin/README.md](4d-plugin/README.md) と [4d-plugin/SPEC.md](4d-plugin/SPEC.md) を参照してください。

## テストアプリ visionOCRLib

1. `4d-plugin` でビルドした (または Releases の) `visionOCR.bundle` を `visionOCRLib/Plugins/` に入れる
2. 4D 20 R10 で `visionOCRLib/Project/visionOCRLib.4DProject` を開く (データファイルは新規作成)

詳しくは [visionOCRLib/README.md](visionOCRLib/README.md) を参照してください。

## ライセンス

`4d-plugin/4D Plugin API/` は 4D, Inc. の 4D Plugin SDK (MIT License) です。

# visionOCR 4D プラグイン (macOS)

visionOCR CLI の各サブコマンドを 4D のコマンドにしたものです。処理本体 (`Core/`) は CLI のソースをそのままコピーして使っています。

## コマンド

| 4D コマンド | 元の CLI | 引数 | 戻り値 |
|---|---|---|---|
| `Vision OCR(path; options)` | `visionOCR ocr` | path: Text, options: Object | Object |
| `Vision faces(path; options)` | `visionOCR faces` | path: Text, options: Object | Object |
| `Vision objects(path; options)` | `visionOCR objects` | path: Text, options: Object | Object |
| `Vision barcode(path; options)` | `visionOCR barcode` | path: Text, options: Object | Object |
| `Vision symbologies` | `visionOCR symbologies` | なし | Collection (Text) |

- **path**: 画像または PDF のパス。POSIX パス (`/Users/...`) と、macOS の 4D が返す HFS 形式 (`Macintosh HD:Users:...`、`File.platformPath` や `Get 4D folder` の値) のどちらでも可。
- **options**: CLI のオプションと同じ名前のプロパティ。`min-confidence` のような CLI 名でも `minConfidence` のような camelCase でもよい (ハイフン・大文字小文字は無視)。省略したものは CLI と同じ既定値。オプションが不要なら `New object` を渡す。
  - on/off のオプションは `True`/`False` (文字列 `"on"`/`"off"` も可)
  - カンマ区切りのオプション (`keywords`, `kvLabels`, `blockPresets`, `symbologies`) はコレクションでもテキストでも可
  - `--input` と `--out` はありません (path 引数と戻り値に置き換え)
- **戻り値**: CLI が出力する JSON と同じ中身の Object に `success: True` を足したもの。失敗時は `{success: False; error: "メッセージ"; errorCode: 番号}`。4D のエラーにはならないので `success` を確認してください。
  - `Vision OCR` で `format: "scsv"` のときは `{success; command; format: "scsv"; text}` を返します。
  - 注意を伴う処理があったときは `warnings` (Collection) が付きます。

### オプション一覧 (CLI と同じ)

- **ocr**: lang, format (json|scsv), minConfidence, altCandidates, altCount, altThreshold, parseForm, pdfDpi, granularity (simple|full), keywords, deskew, kvLabels, kvMode (right|right-then-below|below), kvMaxXgap, kvYoverlap, kvMaxYgap, preprocess, preMode (manual|enhance), preContrast, preSharpness, preGamma, preUnsharpRadius, preUnsharpIntensity, twoPass, pass1MinTextHeight, pass2MinTextHeight, mergeIou, ocrRevision (auto|3), langCorrection, blockPresets, rowYFactor, rowXgapFactor, rowMode (lines|grouped), columnsOverlapMin, columnsGapMax, columnsParaGap, blockAlgo (adaptive|legacy), blockVgap, alignTol, paraGapFactor, kvMultiline, engine (vision|livetext|both)
- **faces**: landmarks, quality, cropDir, cropPadding, cropFormat (jpg|png), minConfidence, pdfDpi
- **objects**: top, minConfidence, saliency (off|attention|objectness|both), model, modelMinConfidence, modelCrop (fill|fit|center), pdfDpi
- **barcode**: symbologies, pdfDpi

各オプションの意味は visionOCR 仕様書を参照してください。

## 例

```4d
var $r : Object
$r:=Vision OCR("/Users/you/Desktop/form.jpg"; New object("granularity"; "full"; "kvLabels"; New collection("氏名"; "住所")))
If ($r.success)
	ALERT($r.pages[0].fullText)
Else
	ALERT($r.error)
End if
```

`test/Test_visionOCR.4dm` に全コマンドの呼び出し例があります。

## スレッドと Live Text

- 全コマンドをスレッドセーフ (`threadSafe: true`) として登録しているので、プリエンプティブプロセス (ワーカー) から呼べます。
- 処理中は呼び出したプロセスが止まります。コオペラティブプロセス (4D のメインスレッド) から呼ぶと、その間 4D の画面も固まります。大きな PDF などは `CALL WORKER` でプリエンプティブなワーカーから呼ぶことを勧めます。
- `engine: "livetext"` / `"both"` (VisionKit の Live Text) は内部でメインスレッドを使うため、メインスレッドから呼ぶとデッドロックします。そのためメインスレッドから呼ばれた場合は自動で `vision` に切り替え、`warnings` に記録します。Live Text を使うときはプリエンプティブなワーカーから呼んでください。

## ビルド

必要なもの: macOS 13 以降、Xcode (コマンドラインツール)。Xcode プロジェクトは使わず、`build.sh` が clang / swiftc で直接ビルドします。

```sh
./build.sh                                   # build/visionOCR.bundle (arm64 + x86_64)
ARCHS=arm64 ./build.sh                       # Apple Silicon のみ
INSTALL_TO=~/Projects/MyApp ./build.sh       # MyApp/Plugins/ にもコピー
```

インストール: `visionOCR.bundle` を 4D プロジェクトの `Plugins` フォルダ (`.4DProject` があるフォルダと同じ階層の `Plugins/`) に置き、4D を再起動します。

署名: 既定はアドホック署名 (自分の Mac で使う分には十分)。他の Mac に配る場合は `SIGN_ID="Developer ID Application: ..." ./build.sh` で署名し、公証 (notarytool) してください。

## 構成

```
manifest.json            4D に見せるコマンド定義 (並び順 = セレクタ番号)
Info.plist               バンドル情報
src/4DPlugin-visionOCR.cpp  4D との受け渡し (PluginMain)
src/PluginBridge.swift   オプション変換と各処理の呼び出し (@_cdecl vocr_run)
Core/                    CLI の処理本体のコピー (sync-core.sh で更新)
4D Plugin API/           4D Plugin SDK (github.com/4d/4D-Plugin-SDK, MIT)
```

CLI 側のコードを直したら `./sync-core.sh /path/to/OCRFormCLI` で `Core/` を更新してから再ビルドします。

## 未確認・推測の点

- 対象は 4D v20 LTS 以降を想定 (Object/Collection 引数、threadSafe、Apple Silicon ネイティブのため)。それより前の版では未確認。
- プラグイン ID `32150` は他のプラグインと重ならないよう適当に選んだ値。
- options を省略して呼んだときの挙動 (4D が NULL を渡すか) は未確認。プラグイン側は NULL でも既定値で動くようにしてある。
- HFS パスの変換は非推奨 API (kCFURLHFSPathStyle) を使用。

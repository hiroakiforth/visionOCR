# visionOCR 4D プラグイン コマンド仕様書

対象: visionOCR 4D プラグイン v1.0.0 (macOS) / 4D v20 LTS 以降を想定 / 2026-12-05 時点

macOS 内蔵の Vision フレームワークを使う visionOCR CLI の各サブコマンドを、4D のコマンドとして呼べるようにしたプラグインです。処理内容・オプション・出力は CLI と同じです。

## 1. コマンド一覧

| 4D コマンド | 対応する CLI | 機能 | 戻り値 |
|---|---|---|---|
| `Vision OCR` | `visionOCR ocr` | 文字認識 (手書き含む)。レイアウト、キーワード、キーと値の抽出、フォーム解析 | Object |
| `Vision faces` | `visionOCR faces` | 顔検出 (位置、向き、ランドマーク、撮影品質、切り出し) | Object |
| `Vision objects` | `visionOCR objects` | 画像分類、注目領域 (saliency)、任意の Core ML モデル | Object |
| `Vision barcode` | `visionOCR barcode` | バーコード / QR コードの読み取り | Object |
| `Vision symbologies` | `visionOCR symbologies` | 読み取れるバーコード種類の一覧 | Collection |

テーマ名: `visionOCR`。5 コマンドともスレッドセーフで、プリエンプティブプロセスから呼べます。

## 2. 構文

```
Vision OCR ( path : Text ; options : Object ) : Object
Vision faces ( path : Text ; options : Object ) : Object
Vision objects ( path : Text ; options : Object ) : Object
Vision barcode ( path : Text ; options : Object ) : Object
Vision symbologies : Collection
```

### 引数

| 引数 | 型 | 必須 | 説明 |
|---|---|---|---|
| path | Text | 必須 | 入力する画像 (JPEG, PNG, HEIC, TIFF など) または PDF のパス |
| options | Object | 必須 (中身は空でよい) | オプション。不要なら `New object` を渡す |

**path の書き方**
- POSIX 形式: `/Users/you/Desktop/form.jpg`
- HFS 形式 (macOS 版 4D の `File.platformPath` や `Get 4D folder` の値): `Macintosh HD:Users:you:Desktop:form.jpg`
  - 先頭が起動ディスク名なら `/…`、それ以外のディスク名なら `/Volumes/ディスク名/…` に変換します。
- `~/…` も使えます。
- PDF は全ページを処理します (`pdfDpi` の解像度でラスタライズ)。

**options の書き方 (全コマンド共通)**
- プロパティ名は CLI のオプション名から `--` を除いたもの。`minConfidence` (camelCase) と `min-confidence` (CLI のまま) のどちらでも可。ハイフン、アンダースコア、大文字小文字は区別しません。
- 指定しなかった項目は CLI と同じ既定値になります。
- オン/オフの項目は `True` / `False`。文字列 `"on"` `"off"` `"yes"` `"no"` `"1"` `"0"` も可。
- 複数の値をとる項目 (keywords, kvLabels, blockPresets, symbologies) は Collection、またはカンマ区切りの Text。
- 列挙値 (例: granularity の simple|full) に無い値を渡すとエラー結果を返します。
- CLI の `--input` と `--out` はありません (path 引数と戻り値に置き換え)。

## 3. Vision OCR のオプション

### 基本

| プロパティ | 型 | 既定値 | 説明 |
|---|---|---|---|
| lang | Text | `"ja-JP,en-US"` | 認識言語。カンマ区切り、優先順 |
| format | Text | `"json"` | `json` または `scsv`。scsv は「pageIndex;confidence;text」形式のテキストを `text` に入れて返す |
| granularity | Text | `"simple"` | `simple`: 行のみ。`full`: ブロック、行グループ、キーワード、キーと値も出力 |
| minConfidence | Real | 0.2 | この信頼度未満の行を捨てる |
| pdfDpi | Real | 220 | PDF をラスタライズする解像度 |
| engine | Text | `"vision"` | `vision`: Vision のみ。`livetext`: Live Text のみ (縦書き対応、位置情報なし)。`both`: Vision の結果に Live Text の結果を補う。※7 章参照 |
| ocrRevision | Text | `"3"` | `3`: Vision の認識リビジョン 3 を使う。`auto`: OS に任せる |
| langCorrection | Boolean | True | 言語補正。伝票番号や型番の読み取りでは False を推奨 |

### 候補選択 (Live Text 風)

| プロパティ | 型 | 既定値 | 説明 |
|---|---|---|---|
| altCandidates | Boolean | True | 複数の認識候補から選び直す |
| altCount | Integer | 3 | 見る候補の数 |
| altThreshold | Real | 0.50 | 候補を選び直すときの信頼度しきい値 |

### 傾き補正と前処理

| プロパティ | 型 | 既定値 | 説明 |
|---|---|---|---|
| deskew | Boolean | 画像: True / PDF: False | 書類の輪郭を検出して傾きを補正 |
| preprocess | Boolean | 画像: True / PDF: False | 認識前の画像補正 |
| preMode | Text | `"manual"` | `manual`: グレースケール、コントラスト、ガンマ、シャープ。`enhance`: Apple の書類補正フィルタ |
| preContrast | Real | 1.35 | コントラスト (manual) |
| preSharpness | Real | 0.7 | シャープネス (manual) |
| preGamma | Real | 0.95 | ガンマ (manual) |
| preUnsharpRadius | Real | 1.4 | アンシャープマスクの半径 (manual) |
| preUnsharpIntensity | Real | 0.55 | アンシャープマスクの強さ (manual) |

### 2 パス認識

| プロパティ | 型 | 既定値 | 説明 |
|---|---|---|---|
| twoPass | Boolean | True | 2 回認識して結果を統合。前処理ありのときは「前処理あり画像」と「元画像」、なしのときは最小文字高さを変えた 2 回 |
| pass1MinTextHeight | Real | 0.012 | 1 回目の最小文字高さ (画像の高さに対する比率) |
| pass2MinTextHeight | Real | 0.006 | 2 回目の最小文字高さ |
| mergeIou | Real | 0.60 | 重なった行を同一とみなす重なり率 (IoU) |

### キーワードとキーと値の抽出 (granularity が full のとき)

| プロパティ | 型 | 既定値 | 説明 |
|---|---|---|---|
| keywords | Collection / Text | なし | 探す語。位置を `keywordHits` に返す。認識辞書にも追加される |
| kvLabels | Collection / Text | なし | 項目名 (例: 氏名, 住所)。その右または下の値を `keyValues` に返す |
| kvMode | Text | `"right-then-below"` | 値を探す方向。`right`、`below`、`right-then-below` |
| kvMaxXgap | Real | 0.35 | 項目名と値の横方向の最大距離 |
| kvYoverlap | Real | 0.35 | 右の値とみなす縦方向の最小重なり |
| kvMaxYgap | Real | 0.25 | 下の値とみなす縦方向の最大距離 |
| kvMultiline | Boolean | True | 折り返した値 (住所など) を連結する |
| parseForm | Boolean | False | 氏名、電話、メール、日付、金額、住所を推定して `form` に返す (granularity に関係なく動く) |

### ブロック (段落) のまとめ方 (granularity が full のとき)

| プロパティ | 型 | 既定値 | 説明 |
|---|---|---|---|
| blockAlgo | Text | `"adaptive"` | `adaptive`: 行の高さに応じたしきい値で判定 (推奨)。`legacy`: 従来の固定しきい値 |
| blockVgap | Real | 1.0 | 同じブロックとみなす行間 (行の高さの倍数) |
| alignTol | Real | 0.7 | 左端/右端がそろっているとみなす許容幅 (行の高さの倍数) |
| paraGapFactor | Real | 1.8 | 段落を分ける行間 (ブロック内の行間中央値の倍数) |
| blockPresets | Collection / Text | すべて | `blockCandidates` に出すプリセット。`tight`, `normal`, `loose`, `columns` |
| columnsOverlapMin | Real | 0.32 | columns プリセット (legacy) の重なりしきい値 |
| columnsGapMax | Real | 0.045 | columns プリセット (legacy) の最大間隔 |
| columnsParaGap | Real | 0.070 | columns プリセット (legacy) の段落間隔 |
| rowMode | Text | `"lines"` | `rowBlocks` の作り方。`lines`: 1 行ずつ。`grouped`: 横に並んだ行をまとめる |
| rowYFactor | Real | 0.25 | grouped で同じ行とみなす縦のずれ |
| rowXgapFactor | Real | 1.50 | grouped で連結する横の間隔 |

## 4. Vision faces / objects / barcode のオプション

### Vision faces

| プロパティ | 型 | 既定値 | 説明 |
|---|---|---|---|
| landmarks | Boolean | True | 目、鼻、口などのランドマーク座標を出力 |
| quality | Boolean | True | 撮影品質スコア (0〜1) を出力 |
| minConfidence | Real | 0.0 | この信頼度未満の顔を捨てる |
| cropDir | Text | なし | 指定すると各顔を画像で切り出してこのフォルダに保存 (POSIX または HFS) |
| cropPadding | Real | 0.20 | 切り出すときの余白 (顔の大きさに対する比率) |
| cropFormat | Text | `"jpg"` | `jpg` または `png` |
| pdfDpi | Real | 220 | PDF をラスタライズする解像度 |

写真の EXIF の向きを反映して読み込みます。

### Vision objects

| プロパティ | 型 | 既定値 | 説明 |
|---|---|---|---|
| top | Integer | 10 | 返す分類ラベルの最大数 (1 以上) |
| minConfidence | Real | 0.1 | この信頼度未満のラベルを捨てる |
| saliency | Text | `"both"` | 注目領域。`off`, `attention` (人の目が向く所), `objectness` (物体らしい所), `both` |
| model | Text | なし | 追加で使う Core ML モデル (.mlmodel / .mlmodelc / .mlpackage) のパス |
| modelMinConfidence | Real | 0.0 | Core ML モデルの結果のしきい値 |
| modelCrop | Text | `"fill"` | モデルへの画像の合わせ方。`fill`, `fit`, `center` |
| pdfDpi | Real | 220 | PDF をラスタライズする解像度 |

### Vision barcode

| プロパティ | 型 | 既定値 | 説明 |
|---|---|---|---|
| symbologies | Collection / Text | すべて | 読む種類 (例: `qr`, `ean13`)。名前は `Vision symbologies` の値 |
| pdfDpi | Real | 220 | PDF をラスタライズする解像度 |

### Vision symbologies

引数なし。読み取れるバーコード種類の名前を Text の Collection で返します (例: aztec, codabar, code128, … qr, upce。macOS 15.7 では 24 種類)。

## 5. 戻り値

成功時は CLI が出力する JSON と同じ内容の Object に `success: True` を加えたものです。注意すべき処理があったときは `warnings` (Text の Collection) が付きます。

### 座標の決まり

`bbox` は `{x; y; w; h}`、点は `{x; y}`。すべて画像全体に対する 0〜1 の比率で、原点は左下 (Vision の座標系) です。左上原点のピクセルに直すには x×幅、(1−y−h)×高さ のように計算します。

### Vision OCR

| プロパティ | 型 | 説明 |
|---|---|---|
| success | Boolean | True |
| input, lang, granularity, engine ほか | 各種 | 実際に使われたオプションの値 |
| pages | Collection | ページごとの結果 (下表) |
| form | Object | parseForm が True のとき。name, phone, email, date, amount, address, rawHints |
| warnings | Collection | 例: Live Text を vision に切り替えた |

pages の各要素:

| プロパティ | 説明 |
|---|---|
| pageIndex | ページ番号 (0 始まり) |
| fullText | ページ全体のテキスト (行を改行でつなげたもの) |
| lines | 行の Collection。text, confidence, bbox, words (単語ごとの text, confidence, bbox, chars)。Live Text で補った行は source が "livetext" |
| blocks | ブロック (granularity full)。index, bbox, text, paragraphs |
| blockCandidates | プリセットごとのブロック分け (granularity full) |
| rowBlocks | 横方向の行グループ (granularity full) |
| keywordHits | keyword, matchText, bbox, pageIndex |
| keyValues | key, value, keyBox, valueBox, method (right / below), score |
| documentQuad, documentConfidence | 傾き補正で検出した書類の四隅と信頼度 |

format が scsv のとき: `{success; command: "ocr"; format: "scsv"; text}`。

### Vision faces

`{success; command: "faces"; input; landmarks; quality; cropDir; cropPadding; pages}`

pages の各要素: pageIndex (0 始まり), width, height, faces。faces の各要素:

| プロパティ | 説明 |
|---|---|
| index | 顔の番号 |
| bbox, confidence | 顔の位置と信頼度 |
| roll, yaw, pitch | 顔の向き (ラジアン) |
| captureQuality | 撮影品質 0〜1 (quality が True のとき) |
| landmarks | confidence と regions (faceContour, leftEye, rightEye, leftEyebrow, rightEyebrow, leftPupil, rightPupil, nose, noseCrest, medianLine, outerLips, innerLips → 点の Collection) |
| cropPath | 切り出し画像のパス (cropDir 指定時) |

### Vision objects

`{success; command: "objects"; input; pages}`

pages の各要素: page (1 始まり), width, height, classifications (identifier, confidence), saliency (attention / objectness → bbox, confidence), customModel (model, classifications, objects, features)。

### Vision barcode

`{success; command: "barcode"; input; pages}`

pages の各要素: page (1 始まり), width, height, barcodes。barcodes の各要素: symbology, payload (文字列), payloadBase64 (文字列にできないデータのとき), confidence, bbox, topLeft, topRight, bottomRight, bottomLeft。

※ ページ番号は OCR と faces が 0 始まり (pageIndex)、objects と barcode が 1 始まり (page) です (CLI と同じ)。

## 6. エラー

エラーは 4D のエラーにはならず、次の Object が返ります。呼び出し後に `success` を確認してください。

`{success: False; error: "メッセージ"; errorCode: 番号}`

| errorCode | 原因 |
|---|---|
| 1, 2 | 画像を開けない / デコードできない |
| 3 | PDF を開けない |
| 10 | PDF からページを作れない |
| 20 | barcode の symbologies に無い名前を指定した |
| 91 | options が Object ではない |
| 92 | path が空 |
| 93 | ファイルが見つからない |
| 94 | オプションの値が不正 (メッセージに使える値を表示) |
| その他 | Vision や Core ML が返したエラー |

## 7. スレッドと Live Text

- 処理中は呼び出したプロセスが止まります。コオペラティブプロセス (4D のメインスレッド) から呼ぶと、その間 4D の画面も固まります。大きな PDF などはプリエンプティブなワーカーから呼ぶことを勧めます。
- `engine` の `livetext` と `both` は、メインスレッドから呼ぶと macOS 側で処理が止まってしまうため、自動で `vision` に切り替えて `warnings` に記録します。Live Text を使うときはプリエンプティブなワーカー (`CALL WORKER`、メソッドプロパティ「プリエンプティブプロセスで実行」) から呼んでください。
- Live Text は Apple シリコン搭載の Mac でのみ動作します。

## 8. 使用例

### 文字認識

```4d
var $r : Object
$r:=Vision OCR("/Users/you/Desktop/form.jpg"; New object("lang"; "ja-JP,en-US"))
If ($r.success)
	ALERT($r.pages[0].fullText)
Else
	ALERT($r.error)
End if
```

### 申込書から項目を取り出す

```4d
var $r; $kv : Object
$r:=Vision OCR($path; New object(\
	"granularity"; "full"; \
	"kvLabels"; New collection("氏名"; "住所"; "電話番号"); \
	"parseForm"; True))
For each ($kv; $r.pages[0].keyValues)
	// $kv.key, $kv.value
End for each
// $r.form.name, $r.form.phone など
```

### 4D の File オブジェクトから

```4d
var $file : 4D.File
$file:=File("/RESOURCES/sample.pdf")
$r:=Vision OCR($file.platformPath; New object("pdfDpi"; 300))
```

### 顔を切り出す

```4d
$r:=Vision faces($path; New object("cropDir"; System folder(Desktop)+"faces"; "cropFormat"; "png"))
// $r.pages[0].faces.length = 検出した顔の数
```

### QR コードを読む

```4d
$r:=Vision barcode($path; New object("symbologies"; New collection("qr")))
If ($r.pages[0].barcodes.length>0)
	ALERT($r.pages[0].barcodes[0].payload)
End if
```

### Live Text をワーカーで使う

```4d
// 呼び出し側
CALL WORKER("visionOCR"; "OCR_LiveText"; $path)

// メソッド OCR_LiveText (プロパティ: プリエンプティブプロセスで実行)
#DECLARE($path : Text)
var $r : Object
$r:=Vision OCR($path; New object("engine"; "both"))
// 結果を CALL FORM などで画面側に返す
```

## 9. インストールと動作環境

- macOS 13 以降 (ビルド確認: macOS 15.7、Xcode 26.3)。Apple シリコンと Intel の両対応。
- `visionOCR.bundle` を 4D プロジェクトの `Plugins` フォルダに置き、4D を再起動します。
- 配布するときは Developer ID 署名と公証が必要です (自分の Mac で使うだけならそのままで可)。

## 10. 未確認の点

- 4D 上での読み込みと実行はまだ確認していません (4D を使わない読み込みテストは成功)。
- 4D v19 以前での動作は未確認です。
- options を省略して呼んだときの 4D の挙動は未確認です (プラグイン側は省略時も既定値で動くよう作ってあります)。
- プラグイン ID 32150 は仮の値です。

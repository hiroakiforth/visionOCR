# visionOCRLib

visionOCR プラグイン (macOS Vision) を使った 4D 20 の画像解析アプリです。
4D 20 R10 で `Project/visionOCRLib.4DProject` を開くと、メイン画面が開きます。

## コードの構成

処理は機能ごとにクラスに分けてあります (`Project/Sources/Classes`)。

| クラス | 役割 |
|---|---|
| `VOL_App` | 画面のコントローラ。ボタンやリストの操作はすべてここ (`Form.app`) |
| `VOL_Library` | ライブラリ (IMAGES テーブル) の追加・削除・結果の保存、プレビュー画像の作成 |
| `VOL_Viewer` | 中央のビューア (Webエリア + `Resources/viewer/viewer.html`) とのやり取り |
| `VOL_Options` | オプションの初期値と、プラグインに渡す options の組み立て |
| `VOL_ResultView` | プラグインの結果を、一覧・枠・テキストに変換 (OCR の表示単位もここ) |
| `VOL_Util` | パス変換や表示用の整形 (シングルトン `cs.VOL_Util.me`) |

プロジェクトメソッドは、クラスにできないものだけを残しています。

| メソッド | 役割 |
|---|---|
| `VOL_Main` | メイン画面を開く (On Startup から) |
| `VOL_Worker_Run` | ワーカーでプラグインを呼ぶ (プリエンプティブ対応) |
| `VOL_OnResult` | ワーカーの結果を画面に返す (CALL FORM の受け口) |
| `VOL_OnBoxClick` | ビューアで枠をクリックしたとき JavaScript から呼ばれる |
| `VOL_SelectItem` | 上の続き。一覧の行を選ぶ (CALL FORM の受け口) |

On Startup はヘッドレス起動 (`4D --headless`) のときだけ構文チェックを行い、結果を `compile_check.json` に書いて終了します。

## サンプルデータ

- `data.4DD` と `Media/` には、テスト画像を登録済みのサンプルデータが入っています。そのまま開けば一覧に画像が並びます。
- `samples/livetext_test.png` は縦書きの Live Text テスト用の画像です (ヘッドレス起動時に `VOL_Test_LiveText` が読み、結果を `livetext_test.json` に書きます)。
- `Plugins/visionOCR.bundle` (ビルド済みのプラグイン) を同梱しています。macOS universal (arm64 / x86_64)、ad-hoc 署名です。ダウンロードしたものが Gatekeeper で止まる場合は `xattr -dr com.apple.quarantine Plugins/visionOCR.bundle` で解除してください。自分でビルドするときは `4d-plugin` を `./build.sh` でビルドし、できた `visionOCR.bundle` で置き換えます。`Plugins` の中に別名の古いバンドルを残さないでください (同じプラグインが二重に読み込まれます)。
- `SourceImages/` には、取り込んだ元画像のコピーが元のファイル名のまま入ります。`sourcePath` は `Folder(fk database folder)` 基準の相対パス (`SourceImages/<ファイル名>`) で記録されるので、プロジェクトフォルダごと移動・コピーしてもそのまま使えます。旧形式の絶対パスは、起動時に `normalizeSources()` が元画像 (なければ `Media/` のコピー) を `SourceImages/` に置いて相対パスに書き換えます。
- ビューア右下の「枠の表示」で、枠の太さ・色・濃さ・塗りを設定できます。設定はデータフォルダの `viewer_style.json` に保存され、次回起動時にも使われます。

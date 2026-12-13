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

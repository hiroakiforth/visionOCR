//%attributes = {}
// visionOCR プラグインの動作確認用メソッド (4D v20 以降の書き方)
// 使い方: このメソッドをプロジェクトに追加し、$folder を画像のあるフォルダに変えて実行

var $folder; $img : Text
var $r : Object
var $symbols : Collection

$folder:="/Users/you/visionOCR/cli/samples/"  // ← 変更する
$img:=$folder+"form.jpg"

// 1) 文字認識 (オプション省略時は CLI と同じ既定値)
$r:=Vision OCR($img; New object("lang"; "ja-JP,en-US"; "granularity"; "full"))
If ($r.success)
	TRACE  // $r.pages[0].fullText / $r.pages[0].lines などを確認
Else
	ALERT("ocr: "+$r.error)
End if

// 2) 顔検出
$r:=Vision faces($img; New object("landmarks"; True; "cropDir"; System folder(Desktop)+"faces"))

// 3) 物体 (画像分類 + 注目領域)
$r:=Vision objects($img; New object("top"; 5; "saliency"; "attention"))

// 4) バーコード / QR
$r:=Vision barcode($img; New object("symbologies"; New collection("qr"; "ean13")))

// 5) 対応バーコード一覧
$symbols:=Vision symbologies

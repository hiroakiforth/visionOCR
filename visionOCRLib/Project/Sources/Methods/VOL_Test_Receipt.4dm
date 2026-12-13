//%attributes = {}
// VOL_Receipt の動作確認 (架空のレシートの OCR 結果で解析し、結果を返す)
// ヘッドレス起動時に On Startup から呼ばれ、receipt_test.json に書き出される
#DECLARE()->$rc : Object
var $lines : Collection
var $y : Real
var $t : Text
$lines:=New collection
$y:=0.95
// 左の列 (品名など) と右の列 (金額) を別々の行として入れる (Vision と同じく下が 0)
For each ($t; New collection("サンプル商店 渋谷店"; "TEL 03-1234-5678"; "2026年12月06日(土) 14:05"; "牛乳 1000ml|¥198※"; "おにぎり 鮭|"; "2個 x @120|240"; "卵 10個入|¥258軽"; "パン 120x3|360"; "値引|-50"; "小計|¥1,006"; "(内消費税等|¥74)"; "合計|¥1,006"; "お預り|¥2,000"; "お釣|¥994"))
	If (Position("|"; $t)>0)
		$lines.push(New object("text"; Substring($t; 1; Position("|"; $t)-1); "confidence"; 0.9; "bbox"; New object("x"; 0.1; "y"; $y; "w"; 0.4; "h"; 0.02)))
		If (Substring($t; Position("|"; $t)+1)#"")
			$lines.push(New object("text"; Substring($t; Position("|"; $t)+1); "confidence"; 0.9; "bbox"; New object("x"; 0.7; "y"; $y+0.002; "w"; 0.2; "h"; 0.02)))
		End if 
	Else 
		$lines.push(New object("text"; $t; "confidence"; 0.9; "bbox"; New object("x"; 0.1; "y"; $y; "w"; 0.8; "h"; 0.02)))
	End if 
	$y:=$y-0.04
End for each 
$rc:=cs.VOL_Receipt.new().parse(New object("success"; True; "pages"; New collection(New object("pageIndex"; 0; "lines"; $lines))))
$rc.csv:=cs.VOL_Receipt.new().toCSV($rc)
OB REMOVE($rc; "rows")

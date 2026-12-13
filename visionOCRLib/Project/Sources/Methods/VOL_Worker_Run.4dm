//%attributes = {"preemptive":"capable"}
// ワーカーで visionOCR プラグインを呼び、結果をフォームに返す
// コンパイル後はプリエンプティブで動くので、画面が固まらず Live Text も使える
#DECLARE($job : Object)
var $r : Object
var $t : Integer
$t:=Milliseconds
Case of 
	: ($job.mode="ocr")
		$r:=Vision OCR($job.path; $job.options)
	: ($job.mode="faces")
		$r:=Vision faces($job.path; $job.options)
	: ($job.mode="objects")
		$r:=Vision objects($job.path; $job.options)
	: ($job.mode="barcode")
		$r:=Vision barcode($job.path; $job.options)
End case 
If ($r=Null)
	$r:=New object("success"; False; "error"; "プラグインから結果が返りませんでした"; "errorCode"; -1)
End if 
$r.elapsedMs:=Milliseconds-$t
CALL FORM($job.window; "VOL_OnResult"; $job; $r)

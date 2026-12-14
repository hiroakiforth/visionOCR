//%attributes = {}
// ヘッドレス起動時のテスト: ワーカー (インタプリタでは協調プロセス) から Live Text を呼んでも
// 4D が固まらずに戻ってくるかを確かめ、livetext_test.json に書く
#DECLARE($path : Text)
var $r; $out : Object
var $t : Integer
$t:=Milliseconds
$r:=Vision OCR($path; New object("engine"; "both"))
$out:=New object("returned"; True; "elapsedMs"; Milliseconds-$t; "path"; $path)
If ($r#Null)
	$out.success:=$r.success
	$out.warnings:=$r.warnings
	$out.error:=$r.error
	If ($r.pages#Null)
		If ($r.pages.length>0)
			$out.lineCount:=$r.pages[0].lines.length
			$out.text:=Substring(String($r.pages[0].fullText); 1; 400)
		End if 
	End if 
End if 
Folder(fk database folder).file("livetext_test.json").setText(JSON Stringify($out; *))

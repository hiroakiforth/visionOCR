// 起動時にメイン画面を開く
// ヘッドレス起動 (4D --headless) のときは構文チェックとレシート解析のテストを行い、
// 結果を compile_check.json / receipt_test.json に書いて終了する
var $check : Object
If (Bool(Application info.headless))
	$check:=Compile project(New object("targets"; New collection))
	Folder(fk database folder).file("compile_check.json").setText(JSON Stringify($check; *))
	If ($check.success)
		Folder(fk database folder).file("receipt_test.json").setText(JSON Stringify(VOL_Test_Receipt; *))
	End if 
	QUIT 4D
Else 
	VOL_Main
End if 

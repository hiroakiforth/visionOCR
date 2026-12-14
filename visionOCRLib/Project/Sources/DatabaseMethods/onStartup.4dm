// 起動時にメイン画面を開く
// ヘッドレス起動 (4D --headless) のときは構文チェック・レシート解析・Live Text のテストを行い、
// 結果を compile_check.json / receipt_test.json / livetext_test.json に書いて終了する
var $check : Object
var $img : 4D.File
var $result : 4D.File
var $i : Integer
If (Bool(Application info.headless))
	$check:=Compile project(New object("targets"; New collection))
	Folder(fk database folder).file("compile_check.json").setText(JSON Stringify($check; *))
	If ($check.success)
		Folder(fk database folder).file("receipt_test.json").setText(JSON Stringify(VOL_Test_Receipt; *))
		// Live Text: テスト用画像 (samples/livetext_test.*) があればワーカーから呼んで、最大 90 秒待つ
		$result:=Folder(fk database folder).file("livetext_test.json")
		If ($result.exists)
			$result.delete()
		End if 
		$img:=Folder(fk database folder).folder("samples").files().query("name = :1"; "livetext_test").first()
		If ($img#Null)
			CALL WORKER("VOL_LiveTextTest"; "VOL_Test_LiveText"; Convert path system to POSIX($img.platformPath))
			$i:=0
			While (($i<90) & Not($result.exists))
				DELAY PROCESS(Current process; 60)
				$i:=$i+1
			End while 
			If (Not($result.exists))
				$result.setText(JSON Stringify(New object("returned"; False; "error"; "90 秒以内に戻りませんでした (ハング)"); *))
			End if 
		End if 
	End if 
	// データ付きで起動したときは、旧形式のパスを移行しておく (Media 相対・SourceImages 相対)
	If (Data file#"")
		cs.VOL_Library.new().normalizePaths()
		cs.VOL_Library.new().normalizeSources()
	End if 
	QUIT 4D
Else 
	VOL_Main
End if 

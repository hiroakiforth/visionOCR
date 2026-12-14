//%attributes = {}
// ビューアの「枠の表示」(太さ・色・濃さ・塗り) を変えたときに JavaScript ($4d) から呼ばれる
// データフォルダの viewer_style.json に保存し、次回起動時にも同じ表示にする
#DECLARE($json : Text)
var $o : Object
If (Length($json)>0)
	$o:=JSON Parse($json)
	If ($o#Null)
		Folder(fk data folder).file("viewer_style.json").setText(JSON Stringify($o; *))
	End if 
End if 

// =========================================================
// VOL_Viewer : 中央のビューア (Webエリア + Resources/viewer/viewer.html) の操作
// 読み込み完了前の呼び出しは貯めておき、準備ができたら実行する
// =========================================================

property waName : Text
property ready : Boolean
property queue : Collection

Class constructor($waName : Text)
	This.waName:=$waName
	This.ready:=False
	This.queue:=New collection
	
	// viewer.html を読み込む (フォームの On Load で呼ぶ)
Function open()
	var $html : Text
	WA SET PREFERENCE(*; This.waName; WA enable URL drop; False)
	WA SET PREFERENCE(*; This.waName; WA enable contextual menu; False)
	$html:=Convert path system to POSIX(Folder(fk resources folder).file("viewer/viewer.html").platformPath)
	WA OPEN URL(*; This.waName; cs.VOL_Util.me.fileURL($html))
	This.loadStyle()
	
	// 枠の表示スタイル (太さ・色など) の保存先
Function styleFile() : 4D.File
	return Folder(fk data folder).file("viewer_style.json")
	
	// 保存済みの枠スタイルをビューアに送る (読み込み完了後に実行される)
Function loadStyle()
	var $f : 4D.File
	$f:=This.styleFile()
	If ($f.exists)
		This.call("setStyle"; $f.getText())
	End if 
	
	// 読み込み完了 (On End URL Loading) で呼ぶ。貯めていた呼び出しを実行する
Function markReady()
	var $q : Object
	var $list : Collection
	This.ready:=True
	$list:=This.queue
	This.queue:=New collection
	For each ($q; $list)
		Case of 
			: ($q.n<=1)
				This.call($q.f)
			: ($q.n=2)
				This.call($q.f; $q.a1)
			Else 
				This.call($q.f; $q.a1; $q.a2)
		End case 
	End for each 
	
	// viewer.html の JavaScript 関数を呼ぶ
Function call($func : Text; $a1 : Text; $a2 : Text)
	var $n : Integer
	$n:=Count parameters
	// 読み込み完了イベントを取りこぼしても動くよう、関数があれば準備完了とみなす
	If (Not(This.ready))
		If (WA Evaluate JavaScript(*; This.waName; "typeof window.setBoxes"; Is text)="function")
			This.markReady()
		End if 
	End if 
	If (This.ready)
		Case of 
			: ($n<=1)
				WA EXECUTE JAVASCRIPT FUNCTION(*; This.waName; $func; *)
			: ($n=2)
				WA EXECUTE JAVASCRIPT FUNCTION(*; This.waName; $func; *; $a1)
			Else 
				WA EXECUTE JAVASCRIPT FUNCTION(*; This.waName; $func; *; $a1; $a2)
		End case 
	Else 
		This.queue.push(New object("f"; $func; "n"; $n; "a1"; $a1; "a2"; $a2))
	End if 
	
	// 画像を表示 (POSIX パス)
Function setImage($posix : Text)
	This.call("setImage"; cs.VOL_Util.me.fileURL($posix))
	
	// 枠を表示。各要素 {id; bbox {x;y;w;h} (0〜1、左下原点); color; points}
	// $deskew: OCR の傾き補正情報 {quad; confidence} (なければ Null)
Function setBoxes($boxes : Collection; $deskew : Object)
	var $opts : Object
	$opts:=New object("coordMode"; "normalized"; "strokeWidth"; 2)
	If ($deskew#Null)
		$opts.deskew:=$deskew
	End if 
	This.call("setBoxes"; JSON Stringify($boxes); JSON Stringify($opts))
	
	// 枠の位置調整 {dx; dy; sx; sy} を設定 (Null なら初期値)
Function setAdjust($adj : Object)
	If ($adj=Null)
		$adj:=New object("dx"; 0; "dy"; 0; "sx"; 1; "sy"; 1)
	End if 
	This.call("setAdjust"; JSON Stringify($adj))
	
Function selectBox($id : Text)
	This.call("selectBox"; $id)
	
Function clearSelection()
	This.call("clearSelection")
	
	// 画像も枠も消す
Function clear()
	This.call("clearAll")

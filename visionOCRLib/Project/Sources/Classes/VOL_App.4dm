// =========================================================
// VOL_App : メイン画面 (Main フォーム) の操作をまとめたコントローラ
// フォームの On Load で Form.app:=cs.VOL_App.new() として使う
//   viewer  : 中央のビューア      (cs.VOL_Viewer)
//   library : ライブラリのデータ  (cs.VOL_Library)
//   opts    : オプション          (cs.VOL_Options)
//   view    : 結果の表示用変換    (cs.VOL_ResultView)
// 解析はワーカー "VOL_Worker" (メソッド VOL_Worker_Run) で行い、結果は VOL_OnResult → onResult に返る
// =========================================================

property viewer : cs.VOL_Viewer
property library : cs.VOL_Library
property opts : cs.VOL_Options
property view : cs.VOL_ResultView

Class constructor()
	This.viewer:=cs.VOL_Viewer.new("wa")
	This.library:=cs.VOL_Library.new()
	This.opts:=cs.VOL_Options.new()
	This.view:=cs.VOL_ResultView.new()
	
	// ===== 起動 =====
	
Function init()
	var $d : Object
	Form.window:=Current form window
	Use (Storage)
		Storage.vol:=New shared object("window"; Form.window)
	End use 
	
	Form.mode:="ocr"
	Form.busy:=False
	Form.items:=New collection
	Form.item:=Null
	Form.summary:=""
	Form.result:=Null
	Form.current:=Null
	
	$d:=This.opts.defaults()
	Form.ocr:=$d.ocr
	Form.ocrEngine:=$d.ocrEngine
	Form.faces:=$d.faces
	Form.objects:=$d.objects
	Form.saliency:=$d.saliency
	Form.barcode:=$d.barcode
	Form.unitKeys:=$d.unitKeys
	Form.unit:=$d.unit
	
	This.library.normalizePaths()
	This.library.normalizeSources()
	Form.images:=This.library.list()
	This._updateModeUI()
	OBJECT SET ENABLED(*; "btnRun"; False)
	Form.status:="左の「＋ 画像」「＋ フォルダ」を押すか、画像 / PDF / フォルダをライブラリへドロップしてください"
	This.viewer.open()
	
	// ===== 解析モード =====
	
Function setMode($mode : Text)
	Form.mode:=$mode
	This._updateModeUI()
	This.showStored()
	
	// 選択中のモードのボタンを青く塗り、下に線を引く。オプションのページも切り替える
Function _updateModeUI()
	var $modes; $names : Collection
	var $i; $l; $t; $r; $b : Integer
	$modes:=New collection("ocr"; "faces"; "objects"; "barcode")
	$names:=New collection("btnModeOCR"; "btnModeFaces"; "btnModeObjects"; "btnModeBarcode")
	For ($i; 0; $modes.length-1)
		If ($modes[$i]=Form.mode)
			OBJECT SET RGB COLORS(*; $names[$i]; "#FFFFFF"; "#0A84FF")
			OBJECT SET FONT STYLE(*; $names[$i]; Bold)
			OBJECT GET COORDINATES(*; $names[$i]; $l; $t; $r; $b)
			OBJECT SET COORDINATES(*; "rectModeSel"; $l; $b+4; $r; $b+8)
		Else 
			OBJECT SET RGB COLORS(*; $names[$i]; "#B8C2CE"; "#2B3846")
			OBJECT SET FONT STYLE(*; $names[$i]; Plain)
		End if 
	End for 
	FORM GOTO PAGE($modes.indexOf(Form.mode)+1)
	OBJECT SET VISIBLE(*; "lUnit"; Form.mode="ocr")
	OBJECT SET VISIBLE(*; "ddUnit"; Form.mode="ocr")
	OBJECT SET TITLE(*; "txtOpt"; "オプション — "+cs.VOL_Util.me.modeLabel(Form.mode))
	
	// ===== ライブラリ =====
	
Function addFiles($paths : Collection)
	var $added : Integer
	$added:=This.library.addPaths($paths)
	If ($added>0)
		Form.images:=This.library.list()
		LISTBOX SELECT ROW(*; "lbImages"; 1; lk replace selection)
		Form.current:=Form.images[0]
		This.selectImage()
		If ($added=1)
			This.run()  // 1 枚だけのときはすぐ解析する
		Else 
			Form.status:=String($added)+" 件を追加しました"
		End if 
	Else 
		Form.status:="追加できるファイルがありませんでした (対応: JPEG, PNG, HEIC, TIFF, GIF, BMP, WebP, PDF)"
	End if 
	
Function addByDialog()
	ARRAY TEXT($sel; 0)
	var $doc : Text
	var $paths : Collection
	$doc:=Select document(""; "*"; "ライブラリに追加する画像 / PDF を選んでください"; Multiple files; $sel)
	If (OK=1)
		$paths:=New collection
		ARRAY TO COLLECTION($paths; $sel)
		This.addFiles($paths)
	End if 
	
Function addFolderByDialog()
	var $dir : Text
	$dir:=Select folder("ライブラリに追加する画像が入ったフォルダを選んでください")
	If (OK=1)
		This.addFiles(New collection($dir))
	End if 
	
	// リストへのドロップ (On Drop)
Function addDropped()
	var $i : Integer
	var $p : Text
	var $paths : Collection
	$paths:=New collection
	$i:=1
	$p:=Get file from pasteboard($i)
	While ($p#"")
		$paths.push($p)
		$i:=$i+1
		$p:=Get file from pasteboard($i)
	End while 
	This.addFiles($paths)
	
Function deleteCurrent()
	If (Form.current#Null)
		CONFIRM("「"+Form.current.fileName+"」をライブラリから削除しますか？（元のファイルは残ります）"; "削除"; "キャンセル")
		If (OK=1)
			This.library.remove(Form.current.UUID)
			Form.images:=This.library.list()
			Form.current:=Null
			This.selectImage()
		End if 
	End if 
	
	// ライブラリで選んだ画像を表示し、保存済みの結果があれば出す
Function selectImage()
	If (Form.current=Null)
		This.clearResult()
		This.viewer.clear()
		OBJECT SET ENABLED(*; "btnRun"; False)
		Form.status:="左のライブラリから画像を選んでください"
	Else 
		var $e : cs.IMAGESEntity
		var $path : Text
		$e:=This.library.entity(Form.current.UUID)
		$path:=This.library.previewPath($e)
		OBJECT SET ENABLED(*; "btnRun"; Not(Bool(Form.busy)) & ($path#""))
		This.viewer.setAdjust(This.library.adjust(Form.current.UUID))
		If ($path="")
			This.viewer.clear()
			This.clearResult()
			Form.status:="❌ 画像ファイルが見つかりません。データフォルダの Media フォルダごとコピーしてください (元の場所: "+String($e.sourcePath)+")"
			return 
		End if 
		This.viewer.setImage($path)
		This.showStored()
	End if 
	
	// ===== 解析 =====
	
Function run()
	var $e : cs.IMAGESEntity
	var $job : Object
	var $path : Text
	If (Form.current=Null)
		Form.status:="先にライブラリから画像を選んでください"
		return 
	End if 
	If (Bool(Form.busy))
		return 
	End if 
	$e:=This.library.entity(Form.current.UUID)
	$path:=This.library.filePath($e)
	If ($path="")
		Form.status:="❌ 画像ファイルが見つかりません (元の場所: "+String($e.sourcePath)+")"
		return 
	End if 
	Form.busy:=True
	OBJECT SET ENABLED(*; "btnRun"; False)
	Form.status:="⏳ "+cs.VOL_Util.me.modeLabel(Form.mode)+"を実行中…"
	$job:=New object(\
		"mode"; Form.mode; \
		"path"; $path; \
		"uuid"; $e.UUID; \
		"options"; This.opts.build(Form.mode; Form); \
		"window"; Form.window)
	CALL WORKER("VOL_Worker"; "VOL_Worker_Run"; $job)
	
	// ワーカーからの結果 (VOL_OnResult から呼ばれる)
Function onResult($job : Object; $r : Object)
	var $msg : Text
	Form.busy:=False
	OBJECT SET ENABLED(*; "btnRun"; Form.current#Null)
	If (Bool($r.success))
		$r.analyzedAt:=String(Current date; ISO date)+" "+String(Current time; HH MM SS)
		$r.options:=$job.options
		This.library.saveResult($job.uuid; $job.mode; $r)
	End if 
	If (Form.current=Null)
		return 
	End if 
	If (Form.current.UUID#$job.uuid)
		return 
	End if 
	If (Form.mode=$job.mode)
		This.showResult($job.mode; $r)
	End if 
	If (Bool($r.success))
		$msg:="✅ "+cs.VOL_Util.me.modeLabel($job.mode)+"完了 ("+String($r.elapsedMs/1000; "##0.0")+" 秒、"+String(Form.items.length)+" 件)"
		If ($r.warnings#Null)
			If ($r.warnings.length>0)
				$msg:=$msg+"  ⚠ "+$r.warnings.join(" / ")
			End if 
		End if 
	Else 
		$msg:="❌ "+String($r.error)
	End if 
	Form.status:=$msg
	
	// ===== 結果の表示 =====
	
Function showStored()
	var $r : Object
	If (Form.current#Null)
		$r:=This.library.storedResult(Form.current.UUID; Form.mode)
	End if 
	If ($r#Null)
		This.showResult(Form.mode; $r)
		Form.status:="保存済みの結果 ("+String($r.analyzedAt)+")。オプションを変えたら「▶ 解析」でやり直せます"
	Else 
		This.clearResult()
		If (Form.current#Null)
			Form.status:="「▶ 解析」を押すか、リストをダブルクリックすると"+cs.VOL_Util.me.modeLabel(Form.mode)+"を実行します"
		End if 
	End if 
	
Function showResult($mode : Text; $r : Object)
	var $out : Object
	Form.result:=$r
	$out:=This.view.build($mode; $r; Form.unitKeys[Num(Form.unit.index)]; String(Form.unit.currentValue))
	Form.items:=$out.items
	Form.item:=Null
	Form.summary:=$out.summary
	Form.extracted:=$out.data  // レシート・明細行のときの構造化データ (それ以外は Null)
	If (Form.extracted#Null)
		OBJECT SET TITLE(*; "hConf"; "金額")
		OBJECT SET TITLE(*; "hNote"; "個数 × 単価")
		OBJECT SET TITLE(*; "hText"; "品名")
	Else 
		OBJECT SET TITLE(*; "hConf"; "信頼度")
		OBJECT SET TITLE(*; "hNote"; "補足")
		OBJECT SET TITLE(*; "hText"; "内容")
	End if 
	This.viewer.setBoxes($out.boxes; This._deskewInfo($mode; $r))
	
	// OCR で傾き補正した場合、その座標を元画像に戻すための情報 (ビューアに渡す)
Function _deskewInfo($mode : Text; $r : Object) : Object
	If ($mode#"ocr") | ($r.pages=Null)
		return Null
	End if 
	If ($r.pages.length=0)
		return Null
	End if 
	If ($r.pages[0].documentQuad=Null)
		return Null
	End if 
	return New object("quad"; $r.pages[0].documentQuad; "confidence"; Num($r.pages[0].documentConfidence))
	
	// ビューアの「枠の調整」で変えた値を、この画像に保存 (VOL_SaveAdjust から)
Function saveAdjust($json : Text)
	If (Form.current#Null)
		This.library.saveAdjust(Form.current.UUID; JSON Parse($json))
		Form.status:="枠の位置調整をこの画像に保存しました"
	End if 
	
Function clearResult()
	Form.items:=New collection
	Form.item:=Null
	Form.summary:=""
	Form.result:=Null
	Form.extracted:=Null
	This.viewer.setBoxes(New collection)
	
	// 表示単位を切り替えたら、保存済みの結果を描き直す (再解析はしない)
Function unitChanged()
	If (Form.result#Null) & (Form.mode="ocr")
		This.showResult("ocr"; Form.result)
		Form.status:="表示単位: "+String(Form.unit.currentValue)+" ("+String(Form.items.length)+" 件)"
	End if 
	
	// 一覧で行を選んだ → ビューアの枠を強調
Function itemSelected()
	If (Form.item#Null)
		This.viewer.selectBox(String(Form.item.id))
	Else 
		This.viewer.clearSelection()
	End if 
	
	// ビューアで枠をクリックした → 一覧の行を選ぶ
Function selectItem($id : Text)
	var $idx : Collection
	var $row : Integer
	$idx:=Form.items.indices("id = :1"; Num($id))
	If ($idx.length>0)
		$row:=$idx[0]+1
		LISTBOX SELECT ROW(*; "lbItems"; $row; lk replace selection)
		OBJECT SET SCROLL POSITION(*; "lbItems"; $row)
		Form.item:=Form.items[$idx[0]]
	End if 
	
	// ===== 書き出し =====
	
Function copyText()
	If (Form.extracted#Null)
		// レシート・明細行は表計算 (Excel / Numbers) にそのまま貼れるタブ区切り
		SET TEXT TO PASTEBOARD(cs.VOL_Receipt.new().toTSV(Form.extracted))
		Form.status:="明細をタブ区切りでコピーしました (表計算に貼り付けできます)"
	Else 
		SET TEXT TO PASTEBOARD(Form.summary)
		Form.status:="テキストをコピーしました"
	End if 
	
	// レシート・明細行を CSV でデスクトップに保存
Function saveCSV()
	var $f : 4D.File
	var $name : Text
	If (Form.extracted=Null) | (Form.current=Null)
		Form.status:="CSV は文字認識の表示単位「レシート・明細行」で使えます"
		return 
	End if 
	$name:=Replace string(Form.current.fileName; "."; "_")+"_receipt.csv"
	$f:=Folder(fk desktop folder).file($name)
	$f.setText(cs.VOL_Receipt.new().toCSV(Form.extracted); "UTF-8")
	SHOW ON DISK($f.platformPath)
	Form.status:="デスクトップに保存しました: "+$name
	
	// 表示中の結果 (JSON) をデスクトップに保存して Finder で表示
Function saveJSON()
	var $f : 4D.File
	var $name : Text
	If (Form.result=Null) | (Form.current=Null)
		Form.status:="保存する結果がありません"
		return 
	End if 
	If (Form.extracted#Null)
		// レシート・明細行は構造化データ (店名・日付・明細・合計・照合結果) を保存
		$name:=Replace string(Form.current.fileName; "."; "_")+"_receipt.json"
		$f:=Folder(fk desktop folder).file($name)
		$f.setText(JSON Stringify(Form.extracted; *))
	Else 
		$name:=Replace string(Form.current.fileName; "."; "_")+"_"+Form.mode+".json"
		$f:=Folder(fk desktop folder).file($name)
		$f.setText(JSON Stringify(Form.result; *))
	End if 
	SHOW ON DISK($f.platformPath)
	Form.status:="デスクトップに保存しました: "+$name

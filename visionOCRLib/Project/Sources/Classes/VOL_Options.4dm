// =========================================================
// VOL_Options : 右上のオプション画面の初期値と、プラグインに渡す options の組み立て
// =========================================================

Class constructor()
	
	// 画面のオプションの初期値 (Form にそのまま入れる)
Function defaults() : Object
	var $d : Object
	$d:=New object
	$d.ocr:=New object("lang"; "ja-JP,en-US"; "full"; True; "parseForm"; False; "kvLabels"; ""; "keywords"; ""; "minConfidence"; 0.2; "langCorrection"; True; "preprocess"; True)
	$d.ocrEngine:=New object("values"; New collection("Vision (標準)"; "Live Text (縦書き向け)"; "両方"); "index"; 0)
	$d.faces:=New object("landmarks"; True; "quality"; True; "crop"; False)
	$d.objects:=New object("top"; 10; "minConfidence"; 0.1)
	$d.saliency:=New object("values"; New collection("両方"; "注目領域 (attention)"; "物体らしい領域 (objectness)"; "表示しない"); "index"; 0)
	$d.barcode:=New object("symbologies"; "")
	// OCR 結果の表示単位 (解析後に切り替え可能)
	$d.unitKeys:=New collection("line"; "word"; "char"; "row"; "para"; "block"; "cand:tight"; "cand:normal"; "cand:loose"; "cand:columns"; "receipt")
	$d.unit:=New object("values"; New collection("行"; "単語"; "文字"; "横並びの行"; "段落"; "ブロック"; "ブロック (細かく: tight)"; "ブロック (標準: normal)"; "ブロック (大きく: loose)"; "ブロック (段組み: columns)"; "🧾 レシート・明細行"); "index"; 0)
	return $d
	
	// 画面の値 ($ui = Form) から、プラグインに渡す options を作る
Function build($mode : Text; $ui : Object) : Object
	var $o : Object
	var $f : 4D.Folder
	$o:=New object
	Case of 
		: ($mode="ocr")
			$o.lang:=String($ui.ocr.lang)
			$o.minConfidence:=Num($ui.ocr.minConfidence)
			$o.langCorrection:=Bool($ui.ocr.langCorrection)
			$o.parseForm:=Bool($ui.ocr.parseForm)
			If (Not(Bool($ui.ocr.preprocess)))
				$o.preprocess:=False  // オンのときは既定値 (画像: あり / PDF: なし) に任せる
			End if 
			If (Bool($ui.ocr.full))
				$o.granularity:="full"
			Else 
				$o.granularity:="simple"
			End if 
			If (String($ui.ocr.kvLabels)#"")
				$o.kvLabels:=$ui.ocr.kvLabels
				$o.granularity:="full"
			End if 
			If (String($ui.ocr.keywords)#"")
				$o.keywords:=$ui.ocr.keywords
				$o.granularity:="full"
			End if 
			$o.engine:=New collection("vision"; "livetext"; "both")[Num($ui.ocrEngine.index)]
		
		: ($mode="faces")
			$o.landmarks:=Bool($ui.faces.landmarks)
			$o.quality:=Bool($ui.faces.quality)
			If (Bool($ui.faces.crop))
				$f:=Folder(fk desktop folder).folder("visionOCRLib_faces")
				If (Not($f.exists))
					$f.create()
				End if 
				$o.cropDir:=Convert path system to POSIX($f.platformPath)
			End if 
		
		: ($mode="objects")
			$o.top:=Num($ui.objects.top)
			$o.minConfidence:=Num($ui.objects.minConfidence)
			$o.saliency:=New collection("both"; "attention"; "objectness"; "off")[Num($ui.saliency.index)]
		
		: ($mode="barcode")
			If (String($ui.barcode.symbologies)#"")
				$o.symbologies:=$ui.barcode.symbologies
			End if 
	End case 

	return $o

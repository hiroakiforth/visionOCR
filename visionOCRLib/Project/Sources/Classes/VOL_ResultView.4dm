// =========================================================
// VOL_ResultView : プラグインの結果を、画面に出す形に変える
//   items   : 右の一覧 {id; text; conf; note}
//   boxes   : ビューアの枠 {id; bbox; color; points}  ※ 1 ページ目の分だけ
//   summary : 下のテキスト欄
// =========================================================

Class constructor()
	
	// $unit / $unitLabel は OCR の表示単位 (line, word, char, row, para, block, cand:<名前>)
Function build($mode : Text; $r : Object; $unit : Text; $unitLabel : Text) : Object
	var $items; $boxes; $units : Collection
	var $page; $o; $box : Object
	var $sum; $note; $CR; $color; $warn : Text
	var $n : Integer
	var $u : cs.VOL_Util
	
	$u:=cs.VOL_Util.me
	$CR:=Char(Carriage return)
	$items:=New collection
	$boxes:=New collection
	
	If (Not(Bool($r.success)))
		return New object("items"; $items; "boxes"; $boxes; "summary"; "エラー (コード "+String($r.errorCode)+")"+$CR+String($r.error))
	End if 
	If ($unit="")
		$unit:="line"
	End if 
	If ($mode="ocr") & ($unit="receipt")
		return This.receiptView($r)
	End if 
	
	Case of 
		: ($mode="ocr")
			$color:=This.unitColor($unit)
			For each ($page; $r.pages)
				If ($r.pages.length>1)
					$sum:=$sum+"――― "+String($page.pageIndex+1)+" ページ ―――"+$CR
				End if 
				$sum:=$sum+$u.toCR(String($page.fullText))+$CR
			
				// 表示単位 (行 / 単語 / 文字 / 横並びの行 / 段落 / ブロック / ブロック候補) で一覧と枠を作る
				$units:=This.ocrUnits($page; $unit)
				If ($units.length=0) & ($page.lines.length>0) & ($unit#"line")
					$warn:="※「"+$unitLabel+"」のデータがありません。"
					If (($unit="char") | ($unit="word"))
						$warn:=$warn+"この結果には単語・文字の位置が含まれていません。"
					Else 
						$warn:=$warn+"オプションの「詳しく解析」をオンにして、もう一度解析してください。"
					End if 
				End if 
				For each ($o; $units)
					$n:=$n+1
					$note:=""
					If ($r.pages.length>1)
						$note:=String($page.pageIndex+1)+"ページ"
					End if 
					If (Bool($o.livetext))
						$note:=$note+" Live Text"
					End if 
					$items.push(New object("id"; $n; "text"; Replace string($u.toCR(String($o.text)); Char(Carriage return); " "); "conf"; $o.conf; "note"; $note))
					If ($page.pageIndex=0) & ($o.bbox#Null) & (Not(Bool($o.livetext)))
						$boxes.push(New object("id"; $n; "bbox"; $o.bbox; "text"; $o.text; "color"; $color))
					End if 
				End for each 
			
				If ($page.keyValues#Null)
					If ($page.keyValues.length>0)
						$sum:=$sum+$CR+"【項目と値】"+$CR
						For each ($o; $page.keyValues)
							$n:=$n+1
							$sum:=$sum+String($o.key)+": "+String($o.value)+$CR
							$items.push(New object("id"; $n; "text"; String($o.key)+" → "+String($o.value); "conf"; $u.pct(Num($o.score)); "note"; "項目と値"))
							If ($page.pageIndex=0)
								$boxes.push(New object("id"; $n; "bbox"; $o.valueBox; "color"; "#30d158"))
								$boxes.push(New object("id"; $n; "bbox"; $o.keyBox; "color"; "#64d2ff"))
							End if 
						End for each 
					End if 
				End if 
			
				If ($page.keywordHits#Null)
					For each ($o; $page.keywordHits)
						$n:=$n+1
						$items.push(New object("id"; $n; "text"; "🔍 "+String($o.keyword)+" : "+String($o.matchText); "conf"; ""; "note"; "キーワード"))
						If ($page.pageIndex=0)
							$boxes.push(New object("id"; $n; "bbox"; $o.bbox; "color"; "#ff9f0a"))
						End if 
					End for each 
				End if 
				$sum:=$sum+$CR
			End for each 
		
			If ($warn#"")
				$sum:=$warn+$CR+$CR+$sum
			End if 
			If ($r.form#Null)
				$sum:=$sum+"【推定項目】"+$CR
				$sum:=$sum+"氏名: "+String($r.form.name)+$CR
				$sum:=$sum+"電話: "+String($r.form.phone)+$CR
				$sum:=$sum+"メール: "+String($r.form.email)+$CR
				$sum:=$sum+"日付: "+String($r.form.date)+$CR
				$sum:=$sum+"金額: "+String($r.form.amount)+$CR
				$sum:=$sum+"住所: "+String($r.form.address)+$CR
			End if 
		
		: ($mode="faces")
			For each ($page; $r.pages)
				For each ($o; $page.faces)
					$n:=$n+1
					$note:=""
					If ($o.captureQuality#Null)
						$note:="品質 "+$u.pct(Num($o.captureQuality))
					End if 
					If ($o.yaw#Null)
						$note:=$note+"  左右 "+String(Round(Num($o.yaw)*180/Pi; 0))+"°"
					End if 
					If ($o.roll#Null)
						$note:=$note+"  傾き "+String(Round(Num($o.roll)*180/Pi; 0))+"°"
					End if 
					$items.push(New object("id"; $n; "text"; "顔 "+String($n); "conf"; $u.pct(Num($o.confidence)); "note"; $note))
					If ($o.cropPath#Null)
						$sum:=$sum+"顔 "+String($n)+": "+String($o.cropPath)+$CR
					End if 
					If ($page.pageIndex=0)
						$box:=New object("id"; $n; "bbox"; $o.bbox; "text"; "顔 "+String($n); "color"; "#0a84ff")
						If ($o.landmarks#Null)
							$box.points:=$o.landmarks.regions
						End if 
						$boxes.push($box)
					End if 
				End for each 
			End for each 
			$sum:="検出した顔: "+String($n)+" 件"+$CR+$sum
		
		: ($mode="objects")
			For each ($page; $r.pages)
				$sum:=$sum+"【分類】"+$CR
				For each ($o; $page.classifications)
					$n:=$n+1
					$items.push(New object("id"; $n; "text"; $o.identifier; "conf"; $u.pct(Num($o.confidence)); "note"; "分類"))
					$sum:=$sum+String($o.identifier)+"  "+$u.pct(Num($o.confidence))+$CR
				End for each 
				If ($page.saliency#Null)
					If ($page.saliency.attention#Null)
						For each ($o; $page.saliency.attention)
							$n:=$n+1
							$items.push(New object("id"; $n; "text"; "注目領域"; "conf"; $u.pct(Num($o.confidence)); "note"; "attention"))
							If ($page.page=1)
								$boxes.push(New object("id"; $n; "bbox"; $o.bbox; "color"; "#ff9f0a"))
							End if 
						End for each 
					End if 
					If ($page.saliency.objectness#Null)
						For each ($o; $page.saliency.objectness)
							$n:=$n+1
							$items.push(New object("id"; $n; "text"; "物体らしい領域"; "conf"; $u.pct(Num($o.confidence)); "note"; "objectness"))
							If ($page.page=1)
								$boxes.push(New object("id"; $n; "bbox"; $o.bbox; "color"; "#bf5af2"))
							End if 
						End for each 
					End if 
				End if 
				If ($page.customModel#Null)
					If ($page.customModel.objects#Null)
						For each ($o; $page.customModel.objects)
							$n:=$n+1
							$note:=""
							If ($o.labels.length>0)
								$note:=$o.labels[0].identifier
							End if 
							$items.push(New object("id"; $n; "text"; $note; "conf"; $u.pct(Num($o.confidence)); "note"; "Core ML"))
							If ($page.page=1)
								$boxes.push(New object("id"; $n; "bbox"; $o.bbox; "color"; "#30d158"))
							End if 
						End for each 
					End if 
				End if 
			End for each 
		
		: ($mode="barcode")
			For each ($page; $r.pages)
				For each ($o; $page.barcodes)
					$n:=$n+1
					If ($o.payload#Null)
						$note:=String($o.payload)
					Else 
						$note:="(バイナリ) "+String($o.payloadBase64)
					End if 
					$items.push(New object("id"; $n; "text"; $note; "conf"; $u.pct(Num($o.confidence)); "note"; $o.symbology))
					$sum:=$sum+"["+String($o.symbology)+"] "+$note+$CR
					If ($page.page=1)
						$boxes.push(New object("id"; $n; "bbox"; $o.bbox; "color"; "#30d158"))
					End if 
				End for each 
			End for each 
			If ($n=0)
				$sum:="バーコードは見つかりませんでした"
			End if 
	End case 


	return New object("items"; $items; "boxes"; $boxes; "summary"; $sum)
	
	// レシート・明細行: 横に並んだ品名・個数・単価・金額を 1 行にまとめる (cs.VOL_Receipt)
	// data に構造化データ (取り込み用) を入れて返す
Function receiptView($r : Object) : Object
	var $rc; $item; $row : Object
	var $items; $boxes : Collection
	var $n : Integer
	var $u : cs.VOL_Util
	var $color; $label : Text
	$u:=cs.VOL_Util.me
	$rc:=cs.VOL_Receipt.new().parse($r)
	$items:=New collection
	$boxes:=New collection
	For each ($item; $rc.items)
		$n:=$n+1
		$item.id:=$n
		$items.push(New object("id"; $n; "text"; $item.name; "conf"; cs.VOL_Receipt.new().yen($item.amount); "note"; String($item.qty)+" × "+cs.VOL_Receipt.new().yen($item.unitPrice)+" "+String($item.taxMark)))
		If ($item.pageIndex=0)
			$color:="#30d158"
			If ($item.kind="discount")
				$color:="#ff9f0a"
			End if 
			$boxes.push(New object("id"; $n; "bbox"; $item.bbox; "text"; $item.name; "color"; $color))
		End if 
	End for each 
	// 小計・税・合計などの行も一覧の最後に出す
	For each ($row; $rc.rows)
		$label:=""
		Case of 
			: ($row.kind="subtotal")
				$label:="小計"
			: ($row.kind="tax")
				$label:="消費税"
			: ($row.kind="taxable")
				$label:="税率別対象額"
			: ($row.kind="total")
				$label:="合計"
			: ($row.kind="paid")
				$label:="お預り"
			: ($row.kind="change")
				$label:="お釣り"
		End case 
		If ($label#"")
			$n:=$n+1
			$items.push(New object("id"; $n; "text"; "【"+$label+"】 "+$row.text; "conf"; cs.VOL_Receipt.new().yen(Num($row.amount)); "note"; $label))
			If ($row.pageIndex=0)
				$boxes.push(New object("id"; $n; "bbox"; $row.bbox; "color"; "#0a84ff"))
			End if 
		End if 
	End for each 
	OB REMOVE($rc; "rows")
	return New object("items"; $items; "boxes"; $boxes; "summary"; cs.VOL_Receipt.new().toText($rc); "data"; $rc)
	
	// 表示単位ごとの枠の色
Function unitColor($unit : Text) : Text
	Case of 
		: ($unit="line")
			return "#ff453a"
		: ($unit="word")
			return "#ff9f0a"
		: ($unit="char")
			return "#ffd60a"
		: ($unit="row")
			return "#64d2ff"
		: ($unit="para")
			return "#30d158"
		: ($unit="block")
			return "#0a84ff"
	End case 
	return "#bf5af2"
	
	// OCR 結果の 1 ページを、指定した表示単位の要素の一覧にする
	// 戻り値の各要素: {text; conf (Text); bbox; livetext (Boolean)}
Function ocrUnits($page : Object; $unit : Text) : Collection
	var $list : Collection
	var $l; $w; $c; $b; $p; $cand : Object
	var $name : Text
	$list:=New collection
	Case of 
		: ($unit="line")
			For each ($l; $page.lines)
				$list.push(New object("text"; $l.text; "conf"; cs.VOL_Util.me.pct(Num($l.confidence)); "bbox"; $l.bbox; "livetext"; String($l.source)="livetext"))
			End for each 
		
		: ($unit="word") | ($unit="char")
			For each ($l; $page.lines)
				If ($l.words#Null)
					For each ($w; $l.words)
						If ($unit="word")
							$list.push(New object("text"; $w.text; "conf"; cs.VOL_Util.me.pct(Num($w.confidence)); "bbox"; $w.bbox; "livetext"; False))
						Else 
							If ($w.chars#Null)
								For each ($c; $w.chars)
									$list.push(New object("text"; $c.ch; "conf"; cs.VOL_Util.me.pct(Num($c.confidence)); "bbox"; $c.bbox; "livetext"; False))
								End for each 
							End if 
						End if 
					End for each 
				End if 
			End for each 
		
		: ($unit="row")
			If ($page.rowBlocks#Null)
				For each ($b; $page.rowBlocks)
					$list.push(New object("text"; $b.text; "conf"; ""; "bbox"; $b.bbox; "livetext"; False))
				End for each 
			End if 
		
		: ($unit="para")
			If ($page.blocks#Null)
				For each ($b; $page.blocks)
					For each ($p; $b.paragraphs)
						$list.push(New object("text"; $p.text; "conf"; ""; "bbox"; $p.bbox; "livetext"; False))
					End for each 
				End for each 
			End if 
		
		: ($unit="block")
			If ($page.blocks#Null)
				For each ($b; $page.blocks)
					$list.push(New object("text"; $b.text; "conf"; ""; "bbox"; $b.bbox; "livetext"; False))
				End for each 
			End if 
		
		: (Position("cand:"; $unit)=1)
			$name:=Substring($unit; 6)
			If ($page.blockCandidates#Null)
				For each ($cand; $page.blockCandidates)
					If (String($cand.name)=$name)
						For each ($b; $cand.blocks)
							$list.push(New object("text"; $b.text; "conf"; ""; "bbox"; $b.bbox; "livetext"; False))
						End for each 
					End if 
				End for each 
			End if 
	End case 

	return $list

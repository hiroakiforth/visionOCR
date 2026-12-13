// =========================================================
// VOL_Receipt : OCR 結果からレシート・明細書の明細行を組み立てる
//
// 1. 同じ高さに並んだ OCR の行をまとめて「横の行」にする (左から右へ連結)
// 2. 行の右端の金額を取り出し、残りから個数・単価・品名を推定する
// 3. 小計・消費税・合計・お預り・お釣り・値引、日付・時刻・電話・店名を判定する
//
// 使い方 (取り込み処理からも直接使えます):
//   var $rc : Object
//   $rc:=cs.VOL_Receipt.new().parse(Vision OCR($path; New object("granularity"; "full")))
//   For each ($item; $rc.items)   // {name; qty; unitPrice; amount; taxMark; kind; pageIndex; bbox}
//   $rc.total / $rc.subtotal / $rc.tax / $rc.date / $rc.store / $rc.check (明細合計との照合)
//   $csv:=cs.VOL_Receipt.new().toCSV($rc)
// 座標 bbox は Vision と同じ 0〜1・左下原点。推定なので、取り込み前に人の確認を勧めます。
// =========================================================

property amountRe : Text
property qtyRules : Collection
property skipRe : Text

Class constructor()
	// 行の右端の金額: 1 符号 / 2 符号 / 3 数字 / 4 税区分の印
	This.amountRe:="(?:^|\\s|(?=[¥\\\\]))(-|△|▲)?\\s*[¥\\\\]?\\s*(-)?([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)\\s*円?\\s*([※*軽外内非]|[0-9]{1,2}%)?\\s*\\)?\\s*$"
	// 個数・単価の書き方 (上から順に試す)。q = 個数のグループ番号、u = 単価のグループ番号
	This.qtyRules:=New collection(\
		New object("re"; "@\\s*([0-9,]+)\\s*円?\\s*[x×X*]\\s*([0-9]+)"; "q"; 2; "u"; 1); \
		New object("re"; "([0-9]+)\\s*(?:個|点|コ|ケ|本|枚|袋|パック|缶|杯|台|P)?\\s*[x×X*]\\s*@\\s*([0-9,]+)"; "q"; 1; "u"; 2); \
		New object("re"; "([0-9]+)\\s*(?:個|点|コ|ケ|本|枚|袋|パック|缶|杯|台|P)(?!入)\\s*[x×X*]?\\s*(?:@|単価)?\\s*([0-9,]+)?"; "q"; 1; "u"; 2); \
		New object("re"; "([0-9,]+)\\s*円?\\s*[x×X*]\\s*([0-9]+)\\s*(?:個|点|コ)?"; "q"; 2; "u"; 1); \
		New object("re"; "[x×X*]\\s*([0-9]+)"; "q"; 1; "u"; 0); \
		New object("re"; "@\\s*([0-9,]+)"; "q"; 0; "u"; 1))
	// 明細ではない行 (レジ番号、担当者など)
	This.skipRe:="レジ|担当|責任者|No\\.|NO\\.|伝票|取引|会員|残高|ポイント残|点数|登録番号|領収|レシート|ご来店|ありがとう|いらっしゃいませ|お問い合わせ|営業時間"
	
	// ===== 全体 =====
	
	// Vision OCR の結果 (Object) → レシートの構造化データ
Function parse($r : Object) : Object
	var $res; $page; $row : Object
	$res:=New object(\
		"store"; ""; "date"; ""; "time"; ""; "phone"; ""; \
		"items"; New collection; \
		"subtotal"; Null; "tax"; Null; "taxableAmounts"; New collection; "total"; Null; "paid"; Null; "change"; Null; \
		"rows"; New collection; "pending"; "")
	If ($r=Null)
		return $res
	End if 
	If ($r.pages=Null)
		return $res
	End if 
	For each ($page; $r.pages)
		For each ($row; This.rows($page))
			$row.pageIndex:=$page.pageIndex
			This._classify($row; $res)
			$res.rows.push($row)
		End for each 
	End for each 
	This._finish($res)
	return $res
	
	// 1 ページの OCR 行を、同じ高さに並んだ「横の行」にまとめる (上から順)
	// 各要素: {text; x; y; w; h; bbox; lines}
Function rows($page : Object) : Collection
	var $lines; $rows; $sorted : Collection
	var $l; $row; $found : Object
	var $top; $bottom; $overlap; $minH : Real
	
	$lines:=New collection
	For each ($l; $page.lines)
		If ($l.bbox#Null) & (String($l.source)#"livetext") & (String($l.text)#"")
			$lines.push(New object("text"; This._norm($l.text); "x"; $l.bbox.x; "y"; $l.bbox.y; "w"; $l.bbox.w; "h"; $l.bbox.h; "cy"; $l.bbox.y+($l.bbox.h/2)))
		End if 
	End for each 
	$lines:=$lines.orderBy("cy desc")  // Vision は下が 0 なので、上の行から
	
	$rows:=New collection
	For each ($l; $lines)
		$found:=Null
		For each ($row; $rows) Until ($found#Null)
			$top:=$l.y+$l.h
			If ($row.y+$row.h<$top)
				$top:=$row.y+$row.h
			End if 
			$bottom:=$l.y
			If ($row.y>$bottom)
				$bottom:=$row.y
			End if 
			$overlap:=$top-$bottom
			$minH:=$l.h
			If ($row.lineH<$minH)
				$minH:=$row.lineH
			End if 
			If ($overlap>(0.5*$minH))
				$found:=$row
			End if 
		End for each 
		If ($found=Null)
			$rows.push(New object("x"; $l.x; "y"; $l.y; "w"; $l.w; "h"; $l.h; "lineH"; $l.h; "lines"; New collection($l)))
		Else 
			$found.lines.push($l)
			This._union($found; $l)
		End if 
	End for each 
	
	For each ($row; $rows)
		$sorted:=$row.lines.orderBy("x asc")
		$row.text:=$sorted.extract("text").join("  ")
		$row.bbox:=New object("x"; $row.x; "y"; $row.y; "w"; $row.w; "h"; $row.h)
		$row.lines:=$sorted
	End for each 
	return $rows
	
	// ===== 1 行の判定 =====
	
Function _classify($row : Object; $res : Object)
	var $t; $rest; $name : Text
	var $m; $q : Object
	var $amount : Real
	
	$t:=$row.text
	$row.kind:="info"
	
	// 電話・日付・時刻
	$m:=This._match("(0[0-9]{1,4}-[0-9]{1,4}-[0-9]{3,4})"; $t)
	If ($m#Null)
		If ($res.phone="")
			$res.phone:=$m.g[1]
		End if 
		return 
	End if 
	
	$m:=This._match("(20[0-9]{2}|[0-9]{2})\\s*[/年.\\-]\\s*([0-9]{1,2})\\s*[/月.\\-]\\s*([0-9]{1,2})"; $t)
	If ($m#Null)
		If ($res.date="")
			$res.date:=This._year($m.g[1])+"-"+String(Num($m.g[2]); "00")+"-"+String(Num($m.g[3]); "00")
		End if 
		$m:=This._match("([0-9]{1,2}):([0-9]{2})"; $t)
		If ($m#Null) & ($res.time="")
			$res.time:=String(Num($m.g[1]); "00")+":"+$m.g[2]
		End if 
		return 
	End if 
	// 右端の金額
	$m:=This._match(This.amountRe; $t)
	If ($m=Null)
		This._noAmount($row; $res)
		return 
	End if 
	$amount:=This._num($m.g[3])
	If ($m.g[1]#"") | ($m.g[2]#"")
		$amount:=-$amount
	End if 
	$rest:=This._trim(Substring($t; 1; $m.pos-1))
	$row.amount:=$amount
	
	Case of 
		: (This._has($rest; This.skipRe))
			$row.kind:="info"
		: (This._has($rest; "小計|小 計"))
			$row.kind:="subtotal"
			$res.subtotal:=$amount
		: (This._has($rest; "対象|税抜|税込対象"))
			$row.kind:="taxable"
			$res.taxableAmounts.push(New object("label"; $rest; "amount"; $amount))
		: (This._has($rest; "合計|合 計|お会計|総計|ご請求|お買上|お支払")) & (Not(This._has($rest; "消費税|税額|税等")))
			$row.kind:="total"
			$res.total:=$amount
		: (This._has($rest; "消費税|税額|内税|外税|うち税|\\(税|税\\)|税等"))
			$row.kind:="tax"
			If ($res.tax=Null)
				$res.tax:=$amount
			Else 
				$res.tax:=$res.tax+$amount
			End if 
		: (This._has($rest; "釣"))
			$row.kind:="change"
			$res.change:=$amount
		: (This._has($rest; "預|現金|クレジット|カード|電子マネー|PayPay|QR|交通系|iD|QUICPay"))
			$row.kind:="paid"
			If ($res.paid=Null)
				$res.paid:=$amount
			Else 
				$res.paid:=$res.paid+$amount
			End if 
		Else 
			// 明細行 (値引も負の金額の明細として残す)
			$q:=This._qty($rest)
			$name:=This._cleanName($q.rest)
			If ($name="") & ($res.pending#"")
				$name:=$res.pending
				If ($res.pendingQty#Null) & ($q.qty=0) & ($q.unit=0)
					$q.qty:=$res.pendingQty.qty
					$q.unit:=$res.pendingQty.unit
				End if 
			End if 
			$res.pending:=""
			$res.pendingQty:=Null
			If ($name="") & ($res.items.length>0) & ($q.qty=0) & ($q.unit=0)
				$row.kind:="info"  // 名前も個数もない数字だけの行は明細にしない
			Else 
				$row.kind:="item"
				If ($amount<0) | (This._has($name; "値引|割引|引き|クーポン|ポイント利用"))
					$row.kind:="discount"
					If ($amount>0)
						$amount:=-$amount
					End if 
				End if 
				$res.items.push(New object(\
					"name"; $name; "qty"; $q.qty; "unitPrice"; $q.unit; "amount"; $amount; \
					"taxMark"; $m.g[4]; "kind"; $row.kind; "pageIndex"; $row.pageIndex; "bbox"; $row.bbox; "source"; $t))
			End if 
	End case 
	
	// 金額のない行: 店名、次の行の品名、または前の明細の個数・単価
Function _noAmount($row : Object; $res : Object)
	var $q : Object
	var $name : Text
	var $last : Object
	$q:=This._qty($row.text)
	$name:=This._cleanName($q.rest)
	Case of 
		: (($q.qty>0) | ($q.unit>0)) & ($name="") & ($res.items.length>0)
			// 「2個 × @120」だけの行 → 直前の明細に付ける
			$last:=$res.items[$res.items.length-1]
			If ($last.qty=0)
				$last.qty:=$q.qty
			End if 
			If ($last.unitPrice=0)
				$last.unitPrice:=$q.unit
			End if 
			$row.kind:="detail"
		: (This._has($row.text; This.skipRe))
			$row.kind:="info"
		: ($res.store="") & ($res.items.length=0) & ($res.date="")
			$res.store:=$row.text
			$row.kind:="store"
		Else 
			// 品名だけの行 → 次の金額行の品名にする
			$res.pending:=$name
			If ($q.qty>0) | ($q.unit>0)
				$res.pendingQty:=$q
			End if 
			$row.kind:="name"
	End case 
	
	// 個数・単価を取り出す。{qty; unit; rest (取り出した残り)}
Function _qty($text : Text) : Object
	var $rule; $m; $res : Object
	$res:=New object("qty"; 0; "unit"; 0; "rest"; $text)
	For each ($rule; This.qtyRules) Until ($res.rest#$text)
		$m:=This._match($rule.re; $text)
		If ($m#Null)
			If ($rule.q>0)
				$res.qty:=This._num($m.g[$rule.q])
			End if 
			If ($rule.u>0)
				$res.unit:=This._num($m.g[$rule.u])
			End if 
			$res.rest:=Substring($text; 1; $m.pos-1)+" "+Substring($text; $m.pos+$m.len)
		End if 
	End for each 
	return $res
	
	// ===== 仕上げ =====
	
Function _finish($res : Object)
	var $item : Object
	var $sum : Real
	var $target : Variant
	For each ($item; $res.items)
		Case of 
			: ($item.qty>0) & ($item.unitPrice=0) & ($item.amount#0)
				$item.unitPrice:=Round($item.amount/$item.qty; 2)
			: ($item.qty=0) & ($item.unitPrice>0) & ($item.amount#0)
				$item.qty:=Round($item.amount/$item.unitPrice; 2)
			: ($item.qty=0)
				$item.qty:=1
				$item.unitPrice:=$item.amount
		End case 
		$sum:=$sum+$item.amount
	End for each 
	$res.itemsTotal:=$sum
	// 明細の合計と、小計 (なければ合計) を照合
	$target:=$res.subtotal
	If ($target=Null)
		$target:=$res.total
	End if 
	Case of 
		: ($target=Null)
			$res.check:=New object("ok"; Null; "message"; "小計・合計が見つからないため照合できません")
		: ($sum=$target)
			$res.check:=New object("ok"; True; "message"; "明細の合計 "+This.yen($sum)+" が一致しました")
		Else 
			$res.check:=New object("ok"; False; "message"; "明細の合計 "+This.yen($sum)+" と "+This.yen($target)+" に差 "+This.yen($target-$sum)+" があります (読み取り漏れや外税の可能性)")
	End case 
	OB REMOVE($res; "pending")
	OB REMOVE($res; "pendingQty")
	
	// ===== 書き出し =====
	
	// 取り込み用 CSV (UTF-8、1 行 = 1 明細)
Function toCSV($rc : Object) : Text
	var $csv; $CRLF : Text
	var $item : Object
	$CRLF:=Char(Carriage return)+Char(Line feed)
	$csv:="店名,日付,時刻,品名,個数,単価,金額,税区分,種別"+$CRLF
	For each ($item; $rc.items)
		$csv:=$csv+This._csvField($rc.store)+","+$rc.date+","+$rc.time+","+This._csvField($item.name)+","+String($item.qty)+","+String($item.unitPrice)+","+String($item.amount)+","+This._csvField(String($item.taxMark))+","+$item.kind+$CRLF
	End for each 
	return $csv
	
	// 表計算に貼り付ける用 (タブ区切り)
Function toTSV($rc : Object) : Text
	var $t; $CR; $TAB : Text
	var $item : Object
	$CR:=Char(Carriage return)
	$TAB:=Char(Tab)
	$t:="品名"+$TAB+"個数"+$TAB+"単価"+$TAB+"金額"+$TAB+"税区分"+$CR
	For each ($item; $rc.items)
		$t:=$t+$item.name+$TAB+String($item.qty)+$TAB+String($item.unitPrice)+$TAB+String($item.amount)+$TAB+String($item.taxMark)+$CR
	End for each 
	return $t
	
	// 画面下のテキスト欄用
Function toText($rc : Object) : Text
	var $t; $CR : Text
	var $item : Object
	$CR:=Char(Carriage return)
	$t:="店名: "+$rc.store+$CR+"日付: "+$rc.date+" "+$rc.time+$CR
	If ($rc.phone#"")
		$t:=$t+"電話: "+$rc.phone+$CR
	End if 
	$t:=$t+$CR+"【明細】 "+String($rc.items.length)+" 行"+$CR
	For each ($item; $rc.items)
		$t:=$t+$item.name+"  "+String($item.qty)+" × "+This.yen($item.unitPrice)+" = "+This.yen($item.amount)+" "+String($item.taxMark)+$CR
	End for each 
	$t:=$t+$CR
	If ($rc.subtotal#Null)
		$t:=$t+"小計: "+This.yen($rc.subtotal)+$CR
	End if 
	If ($rc.tax#Null)
		$t:=$t+"消費税: "+This.yen($rc.tax)+$CR
	End if 
	If ($rc.total#Null)
		$t:=$t+"合計: "+This.yen($rc.total)+$CR
	End if 
	If ($rc.paid#Null)
		$t:=$t+"お預り: "+This.yen($rc.paid)+$CR
	End if 
	If ($rc.change#Null)
		$t:=$t+"お釣り: "+This.yen($rc.change)+$CR
	End if 
	$t:=$t+$CR+"照合: "+String($rc.check.message)
	return $t
	
Function yen($v : Real) : Text
	return "¥"+String($v; "###,###,##0.##")
	
	// ===== 文字列の道具 =====
	
	// 全角数字・記号を半角に、¥ をそろえる
Function _norm($t : Text) : Text
	var $i : Integer
	var $from; $to : Collection
	$from:=New collection("０"; "１"; "２"; "３"; "４"; "５"; "６"; "７"; "８"; "９"; "，"; "．"; "－"; "￥"; "＠"; "Ｘ"; "ｘ"; "＊"; "："; "／"; "％"; "（"; "）"; "　")
	$to:=New collection("0"; "1"; "2"; "3"; "4"; "5"; "6"; "7"; "8"; "9"; ","; "."; "-"; "¥"; "@"; "x"; "x"; "*"; ":"; "/"; "%"; "("; ")"; " ")
	For ($i; 0; $from.length-1)
		$t:=Replace string($t; $from[$i]; $to[$i])
	End for 
	return This._trim($t)
	
	// 正規表現の一致。{g (グループの文字列、0 は全体); pos; len} または Null
Function _match($pattern : Text; $text : Text) : Object
	ARRAY LONGINT($pos; 0)
	ARRAY LONGINT($len; 0)
	var $g : Collection
	var $i : Integer
	If (Match regex($pattern; $text; 1; $pos; $len))
		$g:=New collection
		For ($i; 0; Size of array($pos))
			If ($pos{$i}>0)
				$g.push(Substring($text; $pos{$i}; $len{$i}))
			Else 
				$g.push("")
			End if 
		End for 
		return New object("g"; $g; "pos"; $pos{0}; "len"; $len{0})
	End if 
	return Null
	
Function _has($text : Text; $pattern : Text) : Boolean
	return Match regex($pattern; $text; 1)
	
Function _num($s : Text) : Real
	return Num(Replace string($s; ","; ""))
	
Function _year($y : Text) : Text
	If (Length($y)=2)
		return "20"+$y
	End if 
	return $y
	
Function _trim($t : Text) : Text
	var $m : Object
	$m:=This._match("^\\s*(.*?)\\s*$"; $t)
	If ($m=Null)
		return $t
	End if 
	return $m.g[1]
	
	// 品名から記号や商品コードなどを取り除く
Function _cleanName($t : Text) : Text
	var $m : Object
	$t:=This._trim($t)
	$m:=This._match("^(?:[0-9]{4,}\\s+)?(.*?)[\\s※*軽]*$"; $t)  // 先頭の JAN などのコード、末尾の印
	If ($m#Null)
		$t:=$m.g[1]
	End if 
	If (Match regex("^[\\s0-9,.@x×*\\-]*$"; $t; 1))
		return ""  // 数字や記号だけなら品名なし
	End if 
	return This._trim($t)
	
Function _csvField($t : Text) : Text
	If (Position(","; $t)>0) | (Position("\""; $t)>0)
		return "\""+Replace string($t; "\""; "\"\"")+"\""
	End if 
	return $t
	
Function _union($row : Object; $l : Object)
	var $x2; $y2 : Real
	$x2:=$row.x+$row.w
	If ($l.x+$l.w>$x2)
		$x2:=$l.x+$l.w
	End if 
	$y2:=$row.y+$row.h
	If ($l.y+$l.h>$y2)
		$y2:=$l.y+$l.h
	End if 
	If ($l.x<$row.x)
		$row.x:=$l.x
	End if 
	If ($l.y<$row.y)
		$row.y:=$l.y
	End if 
	$row.w:=$x2-$row.x
	$row.h:=$y2-$row.y
	If ($l.h<$row.lineH)
		$row.lineH:=$l.h
	End if 

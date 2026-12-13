// =========================================================
// VOL_Util : 共通の小さな道具 (パス変換、表示用の整形)
// 使い方: cs.VOL_Util.me.realPath($path) など (シングルトン)
// =========================================================

singleton Class constructor()
	
	// 4D のパス (/DATA/… などのファイルシステムパスや POSIX パス) を
	// プラグインや Webエリアで使える実際の POSIX パスにする
Function realPath($path : Text) : Text
	If ($path="")
		return ""
	End if 
	return Convert path system to POSIX(File($path).platformPath)
	
	// POSIX パス → Webエリア用の file:// URL
Function fileURL($posix : Text) : Text
	var $url : Text
	$url:=Replace string($posix; "%"; "%25")
	$url:=Replace string($url; " "; "%20")
	$url:=Replace string($url; "#"; "%23")
	$url:=Replace string($url; "?"; "%3F")
	return "file://"+$url
	
	// 0〜1 の値 → "85%"
Function pct($v : Real) : Text
	return String(Round($v*100; 0))+"%"
	
	// 改行を 4D の表示用 (CR) にそろえる
Function toCR($t : Text) : Text
	var $out : Text
	$out:=Replace string($t; Char(Carriage return)+Char(Line feed); Char(Carriage return))
	return Replace string($out; Char(Line feed); Char(Carriage return))
	
	// 解析モードの表示名
Function modeLabel($mode : Text) : Text
	Case of 
		: ($mode="ocr")
			return "文字認識"
		: ($mode="faces")
			return "顔検出"
		: ($mode="objects")
			return "物体・シーン認識"
		: ($mode="barcode")
			return "バーコード / QR"
	End case 
	return $mode

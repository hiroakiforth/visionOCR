// =========================================================
// VOL_Library : ライブラリ (IMAGES テーブル) の読み書き
// 追加したファイルはデータフォルダの Media に <UUID>.<拡張子> でコピーする (元ファイルはそのまま)
// posixPath には "Media/<UUID>.<拡張子>" (データフォルダからの相対パス) を保存するので、
// プロジェクトを別の場所へ移しても、Media フォルダごと移せばそのまま読める
// 解析結果は IMAGES.results に {ocr; faces; objects; barcode} の形で保存する
// =========================================================

property media : 4D.Folder
property extensions : Collection

Class constructor()
	This.media:=Folder(fk data folder).folder("Media")
	This.extensions:=New collection(".jpg"; ".jpeg"; ".png"; ".heic"; ".heif"; ".tif"; ".tiff"; ".gif"; ".bmp"; ".webp"; ".pdf")
	
	// 一覧用 (新しい順)。{UUID; fileName; thumbnail; addedAt} のコレクション
Function list() : Collection
	return ds.IMAGES.all().orderBy("addedAt desc").toCollection("UUID,fileName,thumbnail,addedAt")
	
Function entity($uuid : Text) : cs.IMAGESEntity
	return ds.IMAGES.get($uuid)
	
	// パス (ファイルまたはフォルダ、HFS / POSIX) をまとめて追加。追加した件数を返す
Function addPaths($paths : Collection) : Integer
	var $file : 4D.File
	var $added : Integer
	For each ($file; This._expand($paths))
		If (This.addFile($file))
			$added:=$added+1
		End if 
	End for each 
	return $added
	
	// 1 ファイルを追加 (対応していない拡張子なら False)
Function addFile($src : 4D.File) : Boolean
	var $e : cs.IMAGESEntity
	var $dst : 4D.File
	var $pic; $thumb : Picture
	If (Not($src.exists))
		return False
	End if 
	If (This.extensions.indexOf(Lowercase($src.extension))<0)
		return False
	End if 
	If (Not(This.media.exists))
		This.media.create()
	End if 
	$e:=ds.IMAGES.new()
	$e.fileName:=$src.fullName
	$e.sourcePath:=Convert path system to POSIX($src.platformPath)
	$e.addedAt:=Timestamp
	$e.save()  // ここで UUID が決まる
	$dst:=$src.copyTo(This.media; $e.UUID+Lowercase($src.extension); fk overwrite)
	$e.posixPath:="Media/"+$dst.fullName  // 相対パス (絶対パスは保存しない)
	READ PICTURE FILE($dst.platformPath; $pic)
	If (OK=1)
		CREATE THUMBNAIL($pic; $thumb; 120; 120; Scaled to fit prop centered)
		$e.thumbnail:=$thumb
	End if 
	$e.save()
	return True
	
	// ライブラリから削除 (コピーしたファイルとプレビューも消す。元ファイルは残る)
Function remove($uuid : Text)
	var $e : cs.IMAGESEntity
	var $f : 4D.File
	$e:=This.entity($uuid)
	If ($e#Null)
		$f:=This.media.file(This._baseName($e.posixPath))
		If ($f.exists)
			$f.delete()
		End if 
		$f:=This.media.folder("previews").file($e.UUID+".jpg")
		If ($f.exists)
			$f.delete()
		End if 
		$e.drop()
	End if 
	
	// ビューアに表示する画像の POSIX パス
	// JPEG / PNG などはそのまま、HEIC / TIFF / PDF は JPEG のプレビューを作って返す (PDF は 1 ページ目)
Function previewPath($e : cs.IMAGESEntity) : Text
	var $src; $prev : 4D.File
	var $dir : 4D.Folder
	var $pic : Picture
	$src:=This.fileOf($e)
	If ($src=Null)
		return ""
	End if 
	If (New collection(".jpg"; ".jpeg"; ".png"; ".gif"; ".webp"; ".bmp").indexOf(Lowercase($src.extension))>=0)
		return Convert path system to POSIX($src.platformPath)
	End if 
	$dir:=This.media.folder("previews")
	If (Not($dir.exists))
		$dir.create()
	End if 
	$prev:=$dir.file($e.UUID+".jpg")
	If (Not($prev.exists))
		READ PICTURE FILE($src.platformPath; $pic)
		If (OK=1)
			WRITE PICTURE FILE($prev.platformPath; $pic; ".jpg")
		End if 
	End if 
	return Convert path system to POSIX($prev.platformPath)
	
	// 画像ファイル (Media 内のコピー) を探す。見つからなければ元ファイルから取り直す。なければ Null
Function fileOf($e : cs.IMAGESEntity) : 4D.File
	var $name : Text
	var $f; $src : 4D.File
	If ($e=Null)
		return Null
	End if 
	$name:=This._baseName(String($e.posixPath))
	If ($name="")
		return Null
	End if 
	// 1. 今のデータフォルダの Media
	$f:=This.media.file($name)
	If ($f.exists)
		return $f
	End if 
	// 2. 旧形式 (絶対パスで保存していた頃) で、その場所にまだある
	If (Position("/"; $e.posixPath)=1)
		$f:=File($e.posixPath)
		If ($f.exists)
			return $f
		End if 
	End if 
	// 3. 追加したときの元ファイルから Media に取り直す
	If (String($e.sourcePath)#"")
		$src:=File($e.sourcePath)
		If ($src.exists)
			If (Not(This.media.exists))
				This.media.create()
			End if 
			return $src.copyTo(This.media; $name; fk overwrite)
		End if 
	End if 
	return Null
	
	// 解析に渡す実際の POSIX パス (見つからなければ "")
Function filePath($e : cs.IMAGESEntity) : Text
	var $f : 4D.File
	$f:=This.fileOf($e)
	If ($f=Null)
		return ""
	End if 
	return Convert path system to POSIX($f.platformPath)
	
	// 旧形式の絶対パスを "Media/<ファイル名>" に書き換える (起動時に 1 回)
Function normalizePaths()
	var $e : cs.IMAGESEntity
	For each ($e; ds.IMAGES.query("posixPath = :1"; "/@"))
		$e.posixPath:="Media/"+This._baseName($e.posixPath)
		$e.save()
	End for each 
	
	// 枠の位置調整 {dx; dy; sx; sy} (画像ごと、なければ Null)
Function adjust($uuid : Text) : Object
	var $e : cs.IMAGESEntity
	$e:=This.entity($uuid)
	If ($e#Null)
		If ($e.results#Null)
			return $e.results.adjust
		End if 
	End if 
	return Null
	
Function saveAdjust($uuid : Text; $adj : Object)
	This.saveResult($uuid; "adjust"; $adj)
	
Function _baseName($path : Text) : Text
	var $parts : Collection
	$parts:=Split string($path; "/")
	If ($parts.length=0)
		return ""
	End if 
	return $parts[$parts.length-1]
	
	// 保存済みの結果 (なければ Null)
Function storedResult($uuid : Text; $mode : Text) : Object
	var $e : cs.IMAGESEntity
	$e:=This.entity($uuid)
	If ($e#Null)
		If ($e.results#Null)
			return $e.results[$mode]
		End if 
	End if 
	return Null
	
	// 結果を保存
Function saveResult($uuid : Text; $mode : Text; $r : Object)
	var $e : cs.IMAGESEntity
	var $res : Object
	$e:=This.entity($uuid)
	If ($e#Null)
		If ($e.results=Null)
			$res:=New object
		Else 
			$res:=OB Copy($e.results)
		End if 
		$res[$mode]:=$r
		$e.results:=$res
		$e.save()
	End if 
	
	// フォルダを中のファイルに展開 (サブフォルダは除く)
Function _expand($paths : Collection) : Collection
	var $p : Text
	var $f : 4D.File
	var $files : Collection
	$files:=New collection
	For each ($p; $paths)
		If (Position("/"; $p)=1)
			$p:=Convert path POSIX to system($p)
		End if 
		Case of 
			: (Test path name($p)=Is a folder)
				For each ($f; Folder($p; fk platform path).files(fk ignore invisible))
					$files.push($f)
				End for each 
			: (Test path name($p)=Is a document)
				$files.push(File($p; fk platform path))
		End case 
	End for each 
	return $files

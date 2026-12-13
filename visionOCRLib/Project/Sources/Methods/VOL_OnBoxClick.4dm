//%attributes = {}
// ビューアで枠をクリックしたときに JavaScript ($4d) から呼ばれる
#DECLARE($id : Text)
CALL FORM(Storage.vol.window; "VOL_SelectItem"; $id)

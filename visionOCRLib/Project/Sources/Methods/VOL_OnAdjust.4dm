//%attributes = {}
// ビューアの「枠の調整」を変えたときに JavaScript ($4d) から呼ばれる
#DECLARE($json : Text)
CALL FORM(Storage.vol.window; "VOL_SaveAdjust"; $json)

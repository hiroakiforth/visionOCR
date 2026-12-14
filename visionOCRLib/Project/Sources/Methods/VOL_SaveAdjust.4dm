//%attributes = {}
// 枠の位置調整をこの画像に保存 (VOL_OnAdjust から CALL FORM で呼ばれる)
#DECLARE($json : Text)
Form.app.saveAdjust($json)

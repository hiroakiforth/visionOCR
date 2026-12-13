//%attributes = {}
// ビューアの枠クリック → 一覧の行を選ぶ (VOL_OnBoxClick から CALL FORM で呼ばれる)
#DECLARE($id : Text)
Form.app.selectItem($id)

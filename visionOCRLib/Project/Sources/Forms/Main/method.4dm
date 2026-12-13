// Main フォーム: 画面の処理はクラス cs.VOL_App (Form.app) にまとめてある
Case of 
	: (Form event code=On Load)
		Form.app:=cs.VOL_App.new()
		Form.app.init()
	: (Form event code=On Unload)
		KILL WORKER("VOL_Worker")
End case 

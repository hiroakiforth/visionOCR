//%attributes = {}
// ワーカーから結果を受け取る (CALL FORM でフォームのプロセスで実行される)
#DECLARE($job : Object; $r : Object)
Form.app.onResult($job; $r)

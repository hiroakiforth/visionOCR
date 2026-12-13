//%attributes = {}
// visionOCRLib のメイン画面を開く (専用プロセス "visionOCRLib" で 1 つだけ)
var $num : Integer
If (Current process name#"visionOCRLib")
	$num:=New process(Current method name; 0; "visionOCRLib"; *)
	BRING TO FRONT($num)
Else 
	$num:=Open form window("Main"; Plain form window; Horizontally centered; Vertically centered; *)
	DIALOG("Main")
	CLOSE WINDOW($num)
End if 

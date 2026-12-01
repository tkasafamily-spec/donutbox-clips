' Starts the oreok Studio helper (hidden) and opens the app in its own window.
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
dir = fso.GetParentFolderName(WScript.ScriptFullName)
url = "http://127.0.0.1:47821/"

Function Up()
  On Error Resume Next
  Up = False
  Set x = CreateObject("MSXML2.ServerXMLHTTP.6.0")
  x.setTimeouts 500, 500, 500, 500
  x.Open "GET", url & "api/ping", False
  x.Send
  If Err.Number = 0 Then
    If x.Status = 200 Then Up = True
  End If
End Function

If Not Up() Then
  sh.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & dir & "\server.ps1""", 0, False
  For i = 1 To 40
    WScript.Sleep 250
    If Up() Then Exit For
  Next
End If

edge = sh.ExpandEnvironmentStrings("%ProgramFiles(x86)%") & "\Microsoft\Edge\Application\msedge.exe"
If Not fso.FileExists(edge) Then edge = sh.ExpandEnvironmentStrings("%ProgramFiles%") & "\Microsoft\Edge\Application\msedge.exe"
If fso.FileExists(edge) Then
  sh.Run """" & edge & """ --app=" & url & " --window-size=1400,920", 1, False
Else
  sh.Run url, 1, False
End If

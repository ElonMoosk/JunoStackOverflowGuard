' Juno StackOverflowGuard - hidden launcher.
' Starts StackOverflowGuard.ps1 without showing a console window.
' Usage: double-click, or run:  wscript.exe "StartGuard.vbs"
Option Explicit
Dim sh, fso, base, ps1
Set sh = CreateObject("WScript.Shell")
Set fso = CreateObject("Scripting.FileSystemObject")
base = fso.GetParentFolderName(WScript.ScriptFullName)
ps1 = base & "\StackOverflowGuard.ps1"
If Not fso.FileExists(ps1) Then
    MsgBox "StackOverflowGuard.ps1 not found next to StartGuard.vbs:" & vbCrLf & ps1, 16, "Juno StackOverflowGuard"
    WScript.Quit 1
End If
sh.Run "powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File """ & ps1 & """", 0, False

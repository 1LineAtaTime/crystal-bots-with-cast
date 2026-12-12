' hide.vbs — invisible launcher for the .ps1 scripts.
'
' OTClient's g_platform.spawnProcess uses ShellExecuteW with SW_SHOWNORMAL
' hardcoded, so launching powershell.exe directly briefly shows (and steals
' focus from) a console window even with -WindowStyle Hidden.
'
' wscript.exe is a Windows GUI-subsystem app (no console), so launching it
' from OTClient creates no window. Then WScript.Shell.Run with intWindowStyle=0
' (SW_HIDE) passes proper hide flags to CreateProcess for PowerShell, so the
' PS console window never appears either.
'
' Usage: wscript hide.vbs <ps1-path> [arg1 arg2 ...]

If WScript.Arguments.Count < 1 Then WScript.Quit 1

Dim shell, cmd, i
Set shell = CreateObject("WScript.Shell")

cmd = "powershell.exe -NoProfile -ExecutionPolicy Bypass -File """ & WScript.Arguments(0) & """"
For i = 1 To WScript.Arguments.Count - 1
    cmd = cmd & " """ & WScript.Arguments(i) & """"
Next

' 0 = SW_HIDE, False = don't wait for completion (fire-and-forget)
shell.Run cmd, 0, False

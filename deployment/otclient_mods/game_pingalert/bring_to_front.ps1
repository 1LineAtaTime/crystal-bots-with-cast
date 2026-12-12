param(
    [Parameter(Mandatory=$true)][int]$TargetPid
)

# Bring the OTClient window to the foreground.
# Windows blocks foreign processes from stealing focus, so we use two tricks:
#   1. ShowWindow(SW_RESTORE) — un-minimizes if needed
#   2. Send a phantom Alt keypress — Windows treats Alt as a user-initiated
#      focus change, which temporarily lifts the foreground-lock timeout
#      and lets the next SetForegroundWindow call succeed.

Add-Type -Namespace Win -Name User32 -MemberDefinition @'
[DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hWnd);
[DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
[DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
'@

$proc = Get-Process -Id $TargetPid -ErrorAction SilentlyContinue
if ($null -eq $proc) { exit 0 }
$hwnd = $proc.MainWindowHandle
if ($hwnd -eq [IntPtr]::Zero) { exit 0 }

# 1. Un-minimize if the window is iconic.
if ([Win.User32]::IsIconic($hwnd)) {
    [void][Win.User32]::ShowWindow($hwnd, 9)  # SW_RESTORE
}

# 2. Send phantom Alt to lift the foreground lock for the current thread.
$shell = New-Object -ComObject WScript.Shell
[void]$shell.SendKeys('%')

# 3. Now SetForegroundWindow is allowed to actually move the window forward.
[void][Win.User32]::SetForegroundWindow($hwnd)

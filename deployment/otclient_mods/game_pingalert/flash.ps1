param(
    [Parameter(Mandatory=$true)][int]$TargetPid,
    [int]$Count = 6
)

# Flash the OTClient taskbar entry (caption + tray button) using FlashWindowEx.
# Works regardless of focus — the standard "you have an alert" Windows behavior.

Add-Type -Namespace Win -Name User32 -MemberDefinition @'
[StructLayout(LayoutKind.Sequential)]
public struct FLASHWINFO {
    public uint cbSize;
    public IntPtr hwnd;
    public uint dwFlags;
    public uint uCount;
    public uint dwTimeout;
}
[DllImport("user32.dll")]
public static extern bool FlashWindowEx(ref FLASHWINFO pwfi);
'@

$proc = Get-Process -Id $TargetPid -ErrorAction SilentlyContinue
if ($null -eq $proc) { exit 0 }
if ($proc.MainWindowHandle -eq [IntPtr]::Zero) { exit 0 }

$fi = New-Object Win.User32+FLASHWINFO
$fi.cbSize    = [System.Runtime.InteropServices.Marshal]::SizeOf($fi)
$fi.hwnd      = $proc.MainWindowHandle
$fi.dwFlags   = 3   # FLASHW_ALL = FLASHW_CAPTION (1) | FLASHW_TRAY (2)
$fi.uCount    = $Count
$fi.dwTimeout = 0

[Win.User32]::FlashWindowEx([ref]$fi) | Out-Null

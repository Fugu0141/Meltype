# Verification branch only. Run on an interactive Windows desktop.
param(
    [string]$SourceProcess = 'Code',
    [ValidateRange(3,30)][int]$Countdown = 5
)
$ErrorActionPreference = 'Stop'
if (-not $env:MELTYPE_IME_PROBE) { throw 'MELTYPE_IME_PROBE is not set. Start the probe from the same CMD.' }
$probe = $env:MELTYPE_IME_PROBE
$arm = "$probe.arm"
$log = "$probe.log"
$expected = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\probe-app\Meltype.exe'))
$running = @(Get-Process -Name Meltype -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $expected })
if ($running.Count -ne 1) { throw "Expected one running verification Meltype at $expected" }
if (-not (Test-Path -LiteralPath $log)) { New-Item -ItemType File -Path $log | Out-Null }
if (Test-Path -LiteralPath $arm) { Remove-Item -LiteralPath $arm }
$before = @(Get-Content -LiteralPath $log).Count
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class ImeProbeNative {
    [StructLayout(LayoutKind.Sequential)] public struct GuiInfo {
        public uint cbSize, flags;
        public IntPtr hwndActive, hwndFocus, hwndCapture, hwndMenuOwner, hwndMoveSize, hwndCaret;
        public int left, top, right, bottom;
    }
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hwnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool GetGUIThreadInfo(uint thread, ref GuiInfo info);
    [DllImport("user32.dll")] public static extern IntPtr GetKeyboardLayout(uint thread);
    [DllImport("imm32.dll")] public static extern IntPtr ImmGetDefaultIMEWnd(IntPtr hwnd);
    [DllImport("user32.dll", SetLastError=true)] public static extern IntPtr SendMessageTimeout(
        IntPtr hwnd, uint msg, UIntPtr wParam, IntPtr lParam, uint flags, uint timeout, out UIntPtr result);
    public static bool GetFocus(uint thread, out IntPtr focus) {
        var info = new GuiInfo();
        info.cbSize = (uint)Marshal.SizeOf(typeof(GuiInfo));
        bool ok = GetGUIThreadInfo(thread, ref info);
        focus = info.hwndFocus;
        return ok;
    }
    public static bool Open(IntPtr ime, out ulong status) {
        UIntPtr result;
        bool sent = SendMessageTimeout(ime, 0x0283, new UIntPtr(6u), new IntPtr(1), 2, 100, out result) != IntPtr.Zero;
        status = result.ToUInt64();
        return sent;
    }
}
'@
Write-Host "Click the text editor in $SourceProcess now. Keep Microsoft IME selected (Japanese keyboard)."
for ($i = $Countdown; $i -gt 0; $i--) { Write-Host "$i ..."; Start-Sleep -Seconds 1 }
$top = [ImeProbeNative]::GetForegroundWindow()
[uint32]$ownerId = 0
$thread = [ImeProbeNative]::GetWindowThreadProcessId($top, [ref]$ownerId)
$owner = Get-Process -Id $ownerId
if ($owner.ProcessName -ne $SourceProcess) { throw "Wrong foreground process: $($owner.ProcessName). No IME action performed." }
$focus = [IntPtr]::Zero
if (-not [ImeProbeNative]::GetFocus($thread, [ref]$focus) -or $focus -eq [IntPtr]::Zero) { throw 'No focused input window.' }
$language = [ImeProbeNative]::GetKeyboardLayout($thread).ToInt64() -band 0xffff
if ($language -ne 0x0411) { throw 'Select the Japanese Microsoft IME using Win+Space first.' }
$ime = [ImeProbeNative]::ImmGetDefaultIMEWnd($focus)
if ($ime -eq [IntPtr]::Zero) { throw 'The focused window has no default IMM32 IME window.' }
if ([ImeProbeNative]::GetForegroundWindow() -ne $top) { throw 'Foreground changed before arming.' }
$focusNow = [IntPtr]::Zero
if (-not [ImeProbeNative]::GetFocus($thread, [ref]$focusNow) -or $focusNow -ne $focus) { throw 'Focus changed before arming.' }
Write-Host "Source: $($owner.ProcessName) PID=$ownerId Focus=$focus"
New-Item -ItemType File -Path $arm -Force | Out-Null
try {
    [uint64]$result = 0
    $sent = [ImeProbeNative]::Open($ime, [ref]$result)
    Write-Host "Native SETOPENSTATUS(ON) delivery=$sent return=$result"
    $started = $false
    for ($i = 0; $i -lt 30; $i++) {
        $new = @(Get-Content -LiteralPath $log | Select-Object -Skip $before)
        if ($new -match ' BEGIN ') {
            $started = $true
            Write-Host 'BEGIN received. SWITCH to the other app NOW!' -ForegroundColor Green
            try { [Console]::Beep(1000, 160) } catch {}
            break
        }
        Start-Sleep -Milliseconds 100
    }
    if (-not $started) {
        Write-Warning 'No BEGIN. The native ON request may not have opened the IME, or Meltype may not handle this input. Check that the correct probe is running.'
    } else {
        Start-Sleep -Seconds 9
    }
    Get-Content -LiteralPath $log | Select-Object -Skip $before
} finally {
    if (Test-Path -LiteralPath $arm) { Remove-Item -LiteralPath $arm }
}

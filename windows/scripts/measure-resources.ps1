[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string]$Executable,
    [ValidateRange(5, 120)] [int]$DurationSeconds = 30,
    [string]$ReportPath,
    [switch]$MoveWindows
)

$ErrorActionPreference = 'Stop'
$Executable = (Resolve-Path -LiteralPath $Executable).Path
$modes = [ordered]@{
    IdleTray = @('--benchmark-idle')
    RunningTray = @('--benchmark-running')
    IdleTimer = @('--benchmark-window')
    RunningTimer = @('--benchmark-window', '--benchmark-running')
    TimerAndAnalytics = @('--benchmark-window', '--benchmark-running', '--benchmark-analytics')
    History = @('--benchmark-history')
    Settings = @('--benchmark-settings')
}
if ($MoveWindows) {
    $modes.HistoryMoving = @('--benchmark-history')
    $modes.SettingsMoving = @('--benchmark-settings')
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class LumaBenchmarkWindow {
    [StructLayout(LayoutKind.Sequential)]
    public struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool GetWindowRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool SetWindowPos(IntPtr window, IntPtr after, int x, int y, int width, int height, uint flags);
}
'@
}

$measurements = foreach ($mode in $modes.GetEnumerator()) {
    Write-Host "Measuring $($mode.Key) for $DurationSeconds seconds"
    $process = Start-Process -FilePath $Executable -ArgumentList $mode.Value -PassThru
    try {
        Start-Sleep -Seconds 3
        $process.Refresh()
        if ($process.HasExited) { throw "Benchmark $($mode.Key) exited during startup." }
        $cpu = $process.TotalProcessorTime.TotalSeconds
        $clock = [Diagnostics.Stopwatch]::StartNew()
        if ($mode.Key.EndsWith('Moving')) {
            $window = $process.MainWindowHandle
            $frame = [LumaBenchmarkWindow+Rect]::new()
            if ($window -eq [IntPtr]::Zero -or ![LumaBenchmarkWindow]::GetWindowRect($window, [ref]$frame)) {
                throw "Benchmark $($mode.Key) has no visible window."
            }
            $offset = 0
            while ($clock.Elapsed.TotalSeconds -lt $DurationSeconds) {
                $offset = ($offset + 4) % 80
                # Move without resizing, changing focus, or altering z-order.
                if (![LumaBenchmarkWindow]::SetWindowPos($window, [IntPtr]::Zero, $frame.Left + $offset, $frame.Top, 0, 0, 0x15)) {
                    throw "Window movement failed for $($mode.Key)."
                }
                Start-Sleep -Milliseconds 33
            }
        } else {
            Start-Sleep -Seconds $DurationSeconds
        }
        $process.Refresh()
        $clock.Stop()
        if ($process.HasExited) { throw "Benchmark $($mode.Key) exited during measurement." }
        [pscustomobject]@{
            Mode = $mode.Key
            Seconds = [math]::Round($clock.Elapsed.TotalSeconds, 2)
            CpuPercentOfOneCore = [math]::Round(($process.TotalProcessorTime.TotalSeconds - $cpu) / $clock.Elapsed.TotalSeconds * 100, 3)
            WorkingSetMiB = [math]::Round($process.WorkingSet64 / 1MB, 2)
            PrivateMiB = [math]::Round($process.PrivateMemorySize64 / 1MB, 2)
            ChildProcesses = @(Get-CimInstance Win32_Process -Filter "ParentProcessId = $($process.Id)").Count
        }
    } finally {
        if (!$process.HasExited) { $process.Kill(); $process.WaitForExit() }
        $process.Dispose()
    }
}

$report = [pscustomobject]@{
    Version = [Diagnostics.FileVersionInfo]::GetVersionInfo($Executable).ProductVersion
    ExecutableBytes = (Get-Item -LiteralPath $Executable).Length
    Windows = (Get-CimInstance Win32_OperatingSystem).Caption
    Build = (Get-CimInstance Win32_OperatingSystem).BuildNumber
    Measurements = @($measurements)
}
if ($ReportPath) { $report | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $ReportPath -Encoding utf8 }
$measurements | Format-Table -AutoSize
"Executable: $($report.ExecutableBytes) bytes; $($report.Windows), build $($report.Build)"

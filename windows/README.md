# Luma for Windows

Native Windows application written in Rust with a Direct2D/DirectWrite timer window
and Win32 notification-area controls. Solar, Prism and Beam use the same
light/dark palettes as Luma for macOS, including the timer gradient, Crystal
dashboard and themed settings. The compact timer stays available in a separate window. Projects, session history and
preferences are stored locally in SQLite.

## Install

The [Windows 1.0.0 stable release](https://github.com/ch3rusha/luma/releases/tag/windows-v1.0.0) is an unsigned x64 release verified on Windows 11. The installer targets Windows 10 version 2004 and later; Windows 10 compatibility was excluded from the verification scope.

- [Download the x64 installer (EXE)](https://github.com/ch3rusha/luma/releases/download/windows-v1.0.0/Luma-1.0.0-Windows-x64-Setup.exe)
- [Download the x64 portable ZIP](https://github.com/ch3rusha/luma/releases/download/windows-v1.0.0/Luma-1.0.0-Windows-x64.zip)

Run the Setup executable for a per-user installation with a Start menu shortcut
and optional desktop shortcut, or extract the portable ZIP and run `Luma.exe`.
Uninstalling preserves the local database and preferences.

## Build release packages

On Windows, install stable Rust with MSVC build tools and Inno Setup 6.3 or later.
From the repository root in PowerShell 7:

```powershell
./windows/scripts/build-release.ps1 -OutputDirectory dist
```

The script runs tests and verifies the native executable, independent timer and workspace navigation, rendering, minimize/restore and portable ZIP,
then writes the installer, ZIP and SHA-256 checksums. On a clean Windows CI
machine, `-VerifyInstaller` also checks installation and uninstallation.
Pushing a `windows-v*` tag matching the Cargo version prepares a draft prerelease.
After completing desktop verification, manually dispatch the release workflow with
the corresponding tag and `stable` enabled to prepare a stable draft.
On a development machine with Luma installed, `-VerifyInstallerIsolated` uses a
separate installation identity. Pass `-PreviousExecutable` with an earlier Luma
executable to additionally verify upgrading the isolated installation.

Run the system integration diagnostic against the built executable with
`--verify-system report.txt`. Add `--expect-hotkey` and press Ctrl+Alt+Shift+F9
within 30 seconds to verify delivery of a real global shortcut. The test uses
temporary data and a separate startup entry, and triggers a test notification and sounds.

## Run on Windows

Install the stable Rust toolchain for Windows and the MSVC build tools. Open
PowerShell in this directory:

```powershell
cargo test
cargo build --release
.\target\release\luma-windows.exe
```

Launching Luma from the Start menu, Explorer or the installer immediately opens
the compact timer and shows Luma in the Windows taskbar. The top-right icons
open Crystal, History and Settings in a separate workspace. Both windows can
remain open side by side and share the same running session. Workspace navigation
brings the timer forward or switches between sections; Ctrl+1 through Ctrl+4
also navigate the four views.

The notification-area icon remains available for background use and quick
controls. Left-click it to return to the timer, or right-click for the timer
menu and Quit. Closing the window returns to the tray; minimizing it keeps
Luma in the taskbar. Only automatic launch at sign-in starts quietly in the
tray. The initial intervals are 25/5/15 minutes, with a long break after four
completed focus sessions. Suspension pauses an active interval.

The timer window supports Tab and Shift+Tab navigation, Space or Enter to
activate the focused control (Start/Pause/Resume when no control is focused),
R to reset, S to skip, P to open the project picker, A for analytics,
H for history, G for settings, and 1/2/3
to select a phase while ready.

The timer is platform independent and also runs its unit tests on macOS and
Linux. The tray and main window require Windows 10 or later.

## Projects and history

Use the project picker in the timer window or the tray menu to choose a project
or work without an assigned project. New project opens a native editor with
six color options. Manage projects supports editing and reversible archiving;
archived projects retain their recorded history. The project is fixed for the
duration of a focus session, including pauses.

Open History from either interface to view completed and ended-early sessions,
their project, start time, actual active duration and status. History loads in
pages of 100 records. Breaks and pauses are excluded.

The database is `%LOCALAPPDATA%\Luma\focus.sqlite3`. SQLite is bundled into the
executable. The versioned tables and checkpoint payload follow the macOS
schema, including confirmed active segments used by analytics. The session,
segment and timer checkpoint commit in one transaction on timer transitions.
Display ticks perform no writes. Sleep and normal exit checkpoint the current
interval as paused; an interrupted process restores only confirmed elapsed
time. On a failed transaction the timer stops and offers Retry save with the
same record IDs. A second ordinary launch opens the existing timer to avoid
concurrent writers.

## Crystal analytics

Open Analytics from the timer window or the tray menu. The dashboard provides:

- Day, Week, Month and Year reports, with hourly, daily and monthly stacked
  focus-time bars colored by project.
- Total focus time, distinct session count, and average session duration (Day)
  or elapsed daily average (other periods).
- Project breakdown and filters for all projects, unassigned work, and
  individual active or archived projects.
- An interactive annual activity heatmap with five intensity levels. Hover on
  a day or chart bucket for its duration; select a heatmap cell to open its Day
  report. Use the date arrows and Today to navigate.

The week begins on Monday. Reports use the Windows local time zone, including
daylight-saving transitions and leap years. Confirmed segments that cross
period boundaries are split by their overlap and actual elapsed duration.
Pauses, breaks, and the unconfirmed portion of a running interval are excluded.
Confirmed work in a paused focus session appears immediately.

The dashboard fetches the bounded union of the displayed period and the
selected calendar year from SQLite. Changing filters and periods inside that
range reuses the cached segments. A saved focus segment or project change
refreshes an open dashboard; painting and hovering do not query SQLite.
Leaving the dashboard or minimizing the workspace releases its graphics and report cache.
The dashboard supports D/W/M/Y for periods, Left/Right for date navigation,
Home for Today, and F5 to refresh.

## Settings

Open Settings from the main timer or the tray menu.

- **General:** choose Solar, Prism or Beam, System/Light/Dark appearance,
  and English, Russian or the Windows display language. Themes and language
  apply immediately to open windows. The tray spark follows the theme and
  current interval. Launch at login registers the quoted executable path in
  the current user's Windows Run key; the app starts quietly in the tray.
  Windows Startup Apps settings can override the registration.
- **Timer:** enter values or use the minus/plus controls to set focus, short break and long break durations (1–180 minutes)
  and the number of focus sessions per cycle (1–20), then click Apply intervals.
  Restore defaults sets 25/5/15 minutes and four sessions. An active or
  paused interval keeps its original duration, including after relaunch;
  the new configuration applies to the next ready interval.
- **Notifications:** independently enable completion banners for focus and
  break intervals and Windows completion sounds. Send a test notification
  or test either system sound from this page. Windows notification settings
  control banner delivery. Reset and skipped intervals do not produce
  completion alerts.
- **Shortcuts:** select a record button and press a chord with Ctrl, Alt or
  Win and another key. Esc cancels and Clear removes an assignment. The six
  actions are Start/Pause, Reset, Next interval, Open timer, Open analytics
  and Open settings. Conflicting or unavailable chords are rejected.

Preferences are stored in the platform-specific `windows_preferences` table
alongside the v2 session database. Updating a ready timer configuration saves
the preferences and checkpoint atomically. Global shortcuts use
`RegisterHotKey` and `WM_HOTKEY` with no keyboard polling. Completion
notifications use the existing tray icon and the sounds use the system's
asynchronous alerts. Autostart is changed only when the user toggles it.

## Resource usage

The process blocks in the Win32 message loop in its ready and paused states.
While running, it schedules a completion deadline. Remaining time is calculated
from a monotonic clock when opening the menu or displaying the timer.
The tray tooltip describes the running phase, and the menu displays a snapshot
of the countdown. The main window creates its graphics resources on demand,
reuses its brushes, text formats and vector icons, and refreshes once per second
while visible and running, including when the workspace is open. Closing or minimizing the timer window releases its
render target and stops the display timer. One SQLite connection is open
while the process runs; projects load at startup, history queries run when
the history window opens or saved records change, and no background writer
or polling loop is needed. Crystal and Settings have no periodic redraw or
database query. The themed tray icon is regenerated only when its palette or
phase changes.

To measure the Release build in PowerShell, quit any existing Luma Windows
instance, then run:

```powershell
$process = Start-Process .\target\release\luma-windows.exe -ArgumentList '--benchmark-idle' -PassThru
Start-Sleep -Seconds 5
$process.Refresh()
$initialCpu = $process.CPU
Start-Sleep -Seconds 30
$process.Refresh()
[pscustomobject]@{
    WorkingSetMiB = [math]::Round($process.WorkingSet64 / 1MB, 2)
    PrivateMiB = [math]::Round($process.PrivateMemorySize64 / 1MB, 2)
    CpuPercentOfOneCore = [math]::Round(($process.CPU - $initialCpu) / 30 * 100, 3)
}
```

Benchmark flags use an isolated in-memory SQLite database. Quit Luma through
the tray. Repeat the measurement with these argument options
for different states:

- `-ArgumentList '--benchmark-running'` — active focus interval in the tray.
- `-ArgumentList '--benchmark-window'` — idle timer window.
- `-ArgumentList @('--benchmark-running', '--benchmark-window')` — active timer window.
- `-ArgumentList '--benchmark-analytics'` — Crystal displaying representative
  sample sessions in its isolated database. Combine with `--benchmark-running`
  to measure a running timer with the dashboard open.
- `-ArgumentList '--benchmark-settings'` — open Settings in the isolated
  database. System hotkeys, autostart registration and completion alerts are
  disabled in benchmark modes.
- `-ArgumentList '--benchmark-history'` — History with representative sessions.

The measurement script runs all seven modes sequentially and can save the
CPU, memory, child process count and executable size as JSON. Add
`-MoveWindows` to measure repeated position changes of History and Settings
without resizing or changing focus:

```powershell
./windows/scripts/measure-resources.ps1 -Executable windows/target/release/luma-windows.exe -MoveWindows -ReportPath dist/windows-resources.json
```

See [release verification](RELEASE-VERIFICATION.md) for the desktop test results and verification scope.

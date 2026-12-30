<p align="center">
  <img src="docs/logo.png" alt="Luma Solar app logo" width="144" />
</p>

<h1 align="center">Luma</h1>

A lightweight native Pomodoro timer for macOS and Windows. Luma (previously Focus) is built with Swift, AppKit and SwiftUI on macOS, with an emphasis on a small footprint and a calm, minimal interface.

A native Rust version for Windows with a themed timer, local SQLite projects and session history, Crystal analytics and settings is available in [windows/](windows/README.md).

## Download

### macOS — stable release

[Download Luma for macOS](https://github.com/ch3rusha/luma/releases/tag/v0.7.4)

- [Luma 0.7.4 DMG](https://github.com/ch3rusha/luma/releases/download/v0.7.4/Luma-0.7.4-macOS-universal.dmg)
- [Luma 0.7.4 ZIP](https://github.com/ch3rusha/luma/releases/download/v0.7.4/Luma-0.7.4-macOS-universal.zip)

Luma requires macOS 26 or later and supports Apple Silicon and compatible Intel Macs. Open the downloaded DMG, drag Luma.app into Applications, and launch it. The ZIP is an alternative containing the same app. Release builds use ad-hoc signing and have not been notarized by Apple. macOS may require approval for this particular app on first launch ([Apple's guidance](https://support.apple.com/en-us/102445)).

### Windows — 1.0.0 stable release

[View the Windows 1.0.0 release](https://github.com/ch3rusha/luma/releases/tag/windows-v1.0.0)

- [Download Windows x64 installer (EXE)](https://github.com/ch3rusha/luma/releases/download/windows-v1.0.0/Luma-1.0.0-Windows-x64-Setup.exe)
- [Download Windows x64 portable ZIP](https://github.com/ch3rusha/luma/releases/download/windows-v1.0.0/Luma-1.0.0-Windows-x64.zip)

Verified on Windows 11 x64. The installer targets Windows 10 version 2004 and later, with Windows 10 compatibility unverified for this release. Run the installer for a per-user installation, or extract the ZIP and open Luma.exe. Windows packages are unsigned.

[All releases](https://github.com/ch3rusha/luma/releases)

## Screenshots

<p align="center">
  <img src="docs/screenshots/timer-solar.png" alt="Luma focus timer in the Solar dark theme" width="510" />
  <img src="docs/screenshots/menu-bar-solar.png" alt="Compact menu-bar focus timer in the Solar dark theme" width="286" />
</p>
<p align="center"><sub>Full focus timer and compact menu-bar popover</sub></p>

### Analytics

<img src="docs/screenshots/analytics-solar.png" alt="Weekly focus analytics in the Solar dark theme, showing project breakdown and annual activity heatmap" width="950" />

### Theme switching

<img src="docs/screenshots/settings-solar.png" alt="Luma settings showing Solar, Prism and Beam themes plus appearance and launch-at-login preferences" width="950" />

All screenshots show Luma 0.7.4 in Solar Dark with demonstration projects and sample session history. Solar, Prism and Beam are available in Settings with System, Light or Dark appearance.

## Features

- Configurable focus, short break and long break durations (25/5/15 minutes by default), with a configurable number of focus sessions per cycle (four by default).
- Quickly switch among built-in 25/5, 50/10 and 90/20 presets or save custom named presets with their own intervals and cycles.
- Start, pause, resume, reset, skip, and select an interval before starting.
- Flow Mode stopwatch for open-ended focus sessions, with pause/resume and manual completion, available in the main window and menu-bar popover.
- An Aurora timer window and compact menu-bar popover with native Liquid Glass controls.
- A theme-aware countdown in the system menu bar, with distinct focus, break and paused states.
- English (default), Russian and system-language options. Change languages in Settings without restarting.
- Solar, Prism and Beam themes with a shared Solar spark logo, independent System, Light and Dark appearance, and live theme switching.
- Automatic light and dark appearance, pause when the Mac goes to sleep, and local timer checkpoint recovery.
- Shared project selection in the menu-bar popover and the main window, with project creation, editing, colors and reversible archiving.
- Optional tasks within projects, with creation, renaming, completion, reopening and per-task focus analytics.
- A local SQLite history of completed and ended-early focus sessions, including sessions without a project and their actual active durations.
- Crystal analytics for day, week, month and year, with project and task breakdowns, comparisons, period navigation, hover durations, an annual activity heatmap and a dedicated Insights section.
- Export complete or project/task-filtered history to CSV, and the selected analytics period to CSV or a paginated PDF report with charts. CSV uses UTF-8 with a BOM, ISO-8601 timestamps in the local time zone, and numeric durations in seconds. Analytics CSV has a period total row and per-bucket project/task rows; session counts are distinct within each row, so a session spanning multiple buckets may appear in several rows.
- Native small and medium macOS widgets for the timer and daily productivity, with current session controls, goal progress, seven-day activity and streaks. The widget extension uses WidgetKit links to dispatch controls to Luma and a read-only widget snapshot; history, settings and the timer database remain in the app. Edit Widgets on the desktop or in Notification Center exposes the widgets when macOS accepts the extension’s signature. On the local ad-hoc build, macOS 27 rejected the WidgetKit descriptors. Use Luma → Widget preview to test all four layouts and timer controls with live data. A valid Apple development signing identity and team are required to continue native-gallery verification.
- A menu-bar-first macOS app with no Dock icon while its windows are closed. Opening Analytics, Settings, History or the timer window temporarily shows the app in the Dock.
- Optional native notifications and sound, configurable system-wide keyboard shortcuts, and launch at login.
- No third-party dependencies.

## Getting started

Building from source requires macOS 26+ and Xcode 26+.

Open `Focus.xcodeproj`, select the **Focus** scheme, then click Run. Luma starts quietly in the menu bar. Click the countdown for compact timer controls. Open Luma from the popover and use the gear in the timer window for Settings. The Dock icon appears only while a full application window is open.

Build and test from a terminal:

```sh
xcodebuild -project Focus.xcodeproj -scheme Focus -configuration Release -destination 'platform=macOS' -derivedDataPath DerivedData build
xcodebuild -project Focus.xcodeproj -scheme Focus -destination 'platform=macOS' -derivedDataPath DerivedData test
```

While a timer is running or paused, the main window and menu-bar popover simplify to the time, current project/task and timer controls. The setup controls return when the timer is ready. Standard window navigation remains available through the app menu.

Select **Flow** to work without a deadline. The timer counts upward, and sessions end when you press the stop button. The elapsed active time is recorded in History and contributes to Crystal analytics and goals; Flow sessions do not advance the Pomodoro cycle.

Choose a project from the project pill before starting a focus session. **New Project…** creates a project; **Manage Projects** edits, archives or restores it. During a focus session the project remains fixed, including during pauses. You can change projects during a break or after ending the current session. Select a project to reveal its task picker. Create, select, rename, complete or reopen a task; the selected task is locked during a focus session and its history survives completion. Crystal lets you expand a project and inspect individual tasks or their time breakdown.

The history button (clock with circular arrow) opens the saved focus-session list. Completed and ended-early sessions appear there; break time and paused time are excluded. Add missed sessions manually, edit the project, task, start time or duration, or delete a session after confirmation. Project and start-time corrections preserve recorded focus segments. Changing a duration replaces its segments with one continuous interval. History changes update Crystal and focus-goal progress.

Open **Analytics** (bar chart icon) from the full timer window. Choose Day, Week, Month or Year, navigate periods, select a project from the sidebar, or click a day on the yearly heatmap. Switching from the current period to Day selects today; historical periods retain their selected date, and returning to the current period restores today. The Overview compares focus time, sessions and average duration with the previous period (current periods compare through the corresponding local time). Insights shows focus by hour and weekday, all-time active-day streaks for the selected filter, longest and average sessions, Pomodoro/Flow breakdowns and completion status. Daily goal insights use the current target for past days and are available across all projects. Analytics, History and Settings share a single window with a segmented navigation control. The Window menu also provides Timer (⌘1), Analytics (⌘2) and History (⌘3).

On a second launch of the already-running application from Finder or Spotlight, Luma opens Analytics. Closing the last full window returns to menu-bar-only mode.

Run the built application without Xcode. You can copy the built `Focus.app` to your Applications folder as `Luma.app` and launch it from Finder or Spotlight:

```sh
open DerivedData/Build/Products/Release/Focus.app
```

## Packaging and publishing

Run `bash Scripts/build-release.sh dist` from the repository root to test, build and package a universal application as DMG and ZIP in the requested output directory. The script checks app signatures and both architectures, verifies the disk image, extracts the ZIP for verification, and generates SHA-256 checksums. A version tag such as `v0.7.4` triggers the release workflow, which requires the tag version to match the app's bundle version and uploads the verified files to GitHub Releases.

## Settings

Click Open Luma in the menu-bar popover, then the gear in the full timer window. The application menu also offers Settings (⌘,). General offers three theme previews and an appearance mode picker. Theme changes apply immediately to open windows, the menu-bar timer, and the running Dock icon. The installed Finder icon always uses the Solar logo. All themes share the same Solar timer layout and menu-bar pill shape, and settings panels use the selected palette. The timer background, project picker, phase selector, progress and controls use the focus or break accent for the current phase.

- **Timer:** choose a built-in preset or create, edit and delete custom presets. The ready Pomodoro timer provides a quick preset menu in the caption below its time readout. Manual changes to interval minutes and the number of focus sessions before a long break use the current values without overwriting a saved preset. Settings take effect immediately when the timer is ready; a running or paused interval keeps its original duration, including after relaunch. Its saved actual focus time is not changed.
- **Goals:** set daily and weekly focus targets in minutes (0 disables a target). Crystal shows goal progress for the selected day or week in All Projects, using confirmed active focus time.
- **Notifications:** choose focus/break completion banners and send a test notification. The app requests banner permission only when explicitly enabled. Completion sound is independent of banners and defaults to on. The focus alert uses the macOS Glass sound, and a break uses Ping. Test either sound in Settings. Skipped and reset intervals do not generate completion alerts.
- **Shortcuts:** record a combination for Start/Pause, Reset, Skip, the menu-bar timer, Analytics or Settings. Shortcuts are initially unassigned. Duplicate or unavailable combinations are rejected. System-wide hot keys use Carbon registration without an accessibility event tap.
- **General:** select a language and turn on launch at login. Luma starts quietly in the menu bar. The login item uses SMAppService and may require approval in System Settings → Login Items.

### System integration smoke check

Quit Luma normally, then run the installed application with `--verify-system /tmp/focus-integration-report.txt`:

```sh
open -n ~/Applications/Luma.app --args --verify-system /tmp/focus-integration-report.txt
```

This explicit diagnostic temporarily registers a shortcut, checks its Carbon callback and tests registering and removing the login item if it was initially off. It requests notification permission if needed and sends one test notification if authorized. It does not open the personal session database. The report records whether macOS registered the login item and delivered the notification. A physical shortcut press and an actual logout/login still require an interactive test.

### Reproducing the logo

The shared Solar mark comprises four quadratic Bézier curves inside a 100 × 100 normalized square, plus a small circular point of light. `LumaMark` in the design system and `Scripts/GenerateIcons.swift` use the same geometry. The three icon color palettes are bundled as `.icns` files. Regenerate them with:

```sh
swift Scripts/GenerateIcons.swift Focus/Resources
```

## Architecture

- `Focus/Core/Timer`: pure timer state machine using monotonic time and actual focus-segment tracking.
- `Focus/Core/Storage`: one local SQLite connection, versioned schema, project/session models and transactional timer checkpoints.
- `Focus/Core/Analytics`: calendar-aware, project-filtered aggregation of confirmed active segments.
- `Focus/Core/Settings`: validated Codable preferences stored in UserDefaults.
- `Focus/Services`: native window activation, local notifications, registered global shortcuts and the system login item.
- `Focus/App`: application lifecycle, shared workspace window, timer/project controller and language settings.
- `Focus/Features/MenuBar`: a fixed-width AppKit status item and on-demand SwiftUI popover.
- `Focus/Features/MainWindow`: a lazily created native window that shares the menu-bar timer.
- `Focus/Features/Projects`: shared project and task pickers, with native editors.
- `Focus/Features/History`: history page, queried on demand when opened or when a session changes.
- `Focus/Features/Analytics`: on-demand Crystal dashboard using Swift Charts and a lightweight Canvas heatmap.
- `Focus/Features/Settings`: themed settings panels with native controls, tabs and shortcut recorder.
- `Focus/DesignSystem`: reusable Aurora gradients and timer controls.
- `Focus/Resources`: English and Russian localization resources.
- `Tests`: deterministic timer, SQLite and analytics tests, including interval recovery, archived projects, period boundaries, daylight-saving transitions and schema migration.

There is one periodic display timer while a session is running and none while it is ready or paused. Closing the popover, timer window or analytics window releases its view hierarchy and associated chart data. When the Mac sleeps or the app is quit normally, the active session is paused and its remaining time is saved. An interrupted process recovers as paused from its last checkpoint.

### Local SQLite data

The database is stored at `~/Library/Application Support/Focus/focus.sqlite3`. Projects, focus sessions, actual active segments and a timer checkpoint are stored in the versioned schema. Active segments are persisted on pause, skip, reset, sleep, quit or completion (including manual Flow completion); the checkpoint is also saved at start and resume. Time on a break or pause is never added to focus history. The display tick performs no database writes. Archived projects retain their historical session links.

Schema v2 added a date-range index. Schema v3 added the session mode, defaulting existing records to Pomodoro. Schema v4 adds project tasks and optional task links to sessions. Both migrations preserve previous records. Analytics aggregates confirmed focus segments, including saved work in a paused session, with exact elapsed durations split across calendar boundaries. The annual heatmap follows the selected date's year and clicking a day switches to its daily report. The currently running portion is included once it is checkpointed as a confirmed segment (pause, completion or early end). No analytics queries or chart updates occur on display ticks. All-time daily streak totals are queried only when Insights is opened or its data/filter changes, and aggregated by local calendar day without retaining the entire history.

Previous 0.1/0.2 timer checkpoints are migrated on first launch. History begins with newly recorded focus time because earlier releases did not record sessions. The session, segment and checkpoint commit atomically. If a transaction fails, Focus preserves the transition in memory, stops the timer and offers a retry rather than duplicating the session.

### Completion sound and menu-bar anchor checks

```sh
open -n ~/Applications/Luma.app --args --verify-completion-sound /tmp/luma-sound-report.txt
open -n ~/Applications/Luma.app --args --benchmark-popover --benchmark-position-report /tmp/luma-position-report.txt
```

The first command completes a one-second focus interval and break against an in-memory database, with banners disabled. It records playback start and completion callback count, then exits. The second reports the native popover window and status-item frames. Both use isolated preferences and do not access personal session history. To check a Space transition without restarting Luma, run `open -n ~/Applications/Luma.app --args --benchmark-idle --benchmark-live-space-report /tmp/luma-space-report.txt` and enter a full-screen window after the first report appears. The second sample is recorded by the same process.

## Visual diagnostic

Render an isolated settings page using the app's own native view:

```sh
open -n ~/Applications/Luma.app --args --benchmark-settings --benchmark-theme solar --benchmark-appearance dark --benchmark-settings-tab shortcuts --benchmark-language ru --benchmark-render /tmp/luma-settings.png
```

This mode exits after rendering and does not access the user's data. Add `--benchmark-titlebar-report /tmp/luma-titlebar.txt` to `--benchmark-window` together with `--benchmark-render` to record the titlebar clearance from native window controls. `--benchmark-render` also accepts `--benchmark-window` and `--benchmark-popover` for checking layout dimensions and simple controls; native visual-effect layers may not appear in the resulting PNG.

## Resource measurements

For repeatable Release measurements, launch with an isolated temporary SQLite database and no user settings:

```sh
open -n DerivedData/Build/Products/Release/Focus.app --args --benchmark-running
```

Use `--benchmark-idle` for the idle mode. Add `--benchmark-theme solar`, `--benchmark-theme prism`, or `--benchmark-theme beam`, and optionally `--benchmark-appearance light` or `--benchmark-appearance dark` to test a specific appearance without changing user preferences. Add `--benchmark-phase shortBreak` or `--benchmark-phase longBreak` to benchmark a break with isolated preferences. Add `--benchmark-flow` to preview or benchmark the stopwatch, or `--benchmark-tasks` to seed and select representative project tasks in an isolated benchmark. Add `--benchmark-window` or `--benchmark-popover` to open the corresponding interface. `--benchmark-analytics` opens Crystal with representative fixture segments **only in its isolated test database**. Add `--benchmark-insights` for additional varied sessions and consecutive days of activity. `--benchmark-settings` opens Settings with system authorization actions disabled, and `--benchmark-close-analytics` opens and then closes the analytics window to measure the return to menu-bar mode. Use Activity Monitor or `top -l 6 -s 2 -pid PID -stats pid,command,cpu,mem,threads,time,idlew` to measure the Focus process.

### Baseline (0.1.0, December 25, 2026)

Release on Apple Silicon, macOS 27.2.1. Five two-second measurement intervals after a five-second warm-up, excluding the first CPU sample. MEM is the process's physical footprint.

| Mode | CPU | Memory |
| --- | --- | --- |
| Idle, popover closed | 0.0–0.1% | 16 MB |
| Active countdown, popover closed | 1.5–2.1% (1.8% average) | 16 MB |

The target for active background use is below 0.5% CPU. Profiling identified AppKit's status-item redraw as the main expense. The initial Release bundle was around 552 KB. These short local measurements are a starting point for tracking regressions.

### 0.2.0 (Aurora window and colored countdown)

Same hardware and six-sample measurement procedure as the baseline above.

| Mode | CPU | Memory |
| --- | --- | --- |
| Idle, window and popover closed | 0.0% | 16 MB |
| Active countdown, menu bar only | 1.5–1.7% (1.6% average) | 16 MB |
| Active countdown, main window open | 2.1–2.8% (2.4% average) | 29–30 MB |

Release bundle size: approximately 960 KB.

### 0.3.0 (SQLite projects and history)

Release with isolated on-disk SQLite databases, using the same measurement procedure.

| Mode | CPU | Memory |
| --- | --- | --- |
| Idle, window and popover closed | 0.0% | 16 MB |
| Active countdown, menu bar only | 1.5–2.1% (1.8% average) | 16 MB |
| Active countdown, main window open | 2.1–2.6% (2.4% average) | 30 MB |

Release bundle size: approximately 2 MB. These measurements use an empty project catalog; no history query or periodic database write runs during the countdown.

### 0.4.0 (Crystal analytics and Dock application)

Release on the same Mac. The analytics benchmark contains representative focus segments in a disposable SQLite database, with the timer running. Idle and main-window measurements were repeated after a ten-second warm-up with benchmark reopen disabled.

| Mode | CPU | Physical memory |
| --- | --- | --- |
| Idle, no windows opened | 0.0% | 17 MB |
| Active countdown, menu bar only | 1.3–1.7% (1.5% average) | 19 MB |
| Active countdown, timer window open | 1.8–6.2% (3.1% average, 2.3% median) | 33–35 MB |
| Active countdown, populated analytics open | 1.2–1.7% (1.4% average) | 42–44 MB |

Release bundle size: approximately 4.1 MB, including the app icon. The timer views observe a separate presentation state so phase controls, project selection and the Aurora background are not invalidated by every one-second countdown update. Display ticks never reload analytics.

## Roadmap

- Further timer controls.

## Русский

Focus — лёгкий нативный Pomodoro-таймер для macOS 26 и новее. Откройте `Focus.xcodeproj` в Xcode, запустите схему Focus и нажмите на таймер в строке меню. Через значок шестерёнки откройте настройки языка, интервалов, уведомлений, сочетаний клавиш и автозапуска. Выберите проект перед запуском таймера. Проекты и история сессий сохраняются в локальной SQLite-базе. Кнопка с диаграммой открывает аналитику Crystal за день, неделю, месяц и год, с разбивкой по проектам и картой активности. Приложение запускается обычным способом из папки Applications и работает в строке меню. Иконка в Dock появляется только на время открытых окон.

### 0.5.0 (Settings and menu-bar-first lifecycle)

Release on the same Mac, with a seven-second warm-up and five two-second CPU measurements after discarding the initial sample.

| Mode | CPU | Physical memory | Dock policy |
| --- | --- | --- | --- |
| Idle | 0.0–0.1% | 17 MB | Accessory |
| Active countdown, menu bar only | 1.1–1.8% (1.5% average) | 17–18 MB | Accessory |
| Active countdown, populated analytics open | 1.5–1.8% (1.7% average) | 43–45 MB | Regular |
| Active countdown, analytics closed | 1.4–2.7% (2.0% average) | 37–41 MB | Accessory |
| Settings open, timer idle | 0.0–3.9% (1.0% average) | 42 MB | Regular |

Release bundle size: approximately 5.2 MB. Physical memory can remain higher after a window closes because loaded native frameworks and caches remain resident. Preferences are saved on changes; registered hot keys, native notifications and login items do not need a polling loop.

### 0.6.0 (Unified workspace and native integration verification)

Release on the same Mac, with the same seven-second warm-up and five two-second CPU measurements.

| Mode | CPU | Physical memory | Dock policy |
| --- | --- | --- | --- |
| Idle | 0.0% | 17 MB | Accessory |
| Active countdown, menu bar only | 1.5–1.9% (1.7% average) | 17–18 MB | Accessory |
| Active countdown, populated analytics open | 0.9–1.3% (1.1% average) | 43–45 MB | Regular |
| Active countdown, analytics closed | 1.2–1.4% (1.3% average) | 38–40 MB | Accessory |

Release bundle size: approximately 5.4 MB. On the installed build, Carbon registration succeeded and the event handler returned two callbacks for two distinct presses, ignoring a repeated press. The native notification was delivered after authorization. SMAppService registered the login item as enabled and removed it again, restoring the original disabled state. A physical global key press and a full logout/login were not exercised in this check.

### 0.6.1

Luma is the new display name. The existing bundle identifier, Xcode target, and local SQLite data directory are retained. The localized shortcut recorder sizes itself for both recording states and the clear button occupies a separate fixed-width hit target.

### 0.7.0 (Themes and Solar logo)

Release on the same Mac, with seven seconds of warm-up and five two-second CPU measurements. Isolated databases and the explicit benchmark theme options were used.

| Mode | CPU | Physical memory | Dock policy |
| --- | --- | --- | --- |
| Solar idle | 0.0% | 17 MB | Accessory |
| Solar active | 1.4–2.0% (1.8% average) | 18 MB | Accessory |
| Prism active | 1.4–1.7% (1.6% average) | 18 MB | Accessory |
| Beam active | 1.5–1.7% (1.6% average) | 17–18 MB | Accessory |
| Beam, light analytics closed | 1.3–1.9% (1.7% average) | 39–42 MB | Accessory |

Release bundle size: approximately 8.6 MB, including all three high-resolution icon assets. Alternate Dock images are loaded only when a full window opens and released when the app returns to accessory mode. Theme preferences and the menu-bar backdrop update on changes; there is still only one timer display tick per second while running.

### 0.7.1 (Themed settings and compact timer)

Release on the same Mac, with seven seconds of warm-up and five two-second CPU measurements.

| Mode | CPU | Physical memory | Dock policy |
| --- | --- | --- | --- |
| Idle | 0.0% | 16–17 MB | Accessory |
| Active countdown | 1.2–1.4% (1.3% average) | 17 MB | Accessory |
| Themed settings open | 0.0–0.1% | 34 MB | Regular |

The popover has a common 260 × 283 pt layout in all three themes. Its footer contains only Open Luma and Quit. Visual diagnostics confirmed settings in all three styles, including the Russian timer, notification and shortcut tabs. The native visual-effect layers are only partially captured in the timer diagnostics.

### 0.7.2 (Completion sounds and menu-bar anchor)

Release measurement using the same isolated benchmark procedure. Idle remained at 0.0% CPU and 17 MB physical memory. The active timer averaged 1.0% CPU (0.8–1.1%) at 17 MB with the app in accessory mode. Native sound assets are loaded only when a sound is played.

The native popover position check reported a 0.5 pt gap between the status item and its window. The completion-sound check reported two playback starts for two natural interval completions, with banners disabled. The new sound settings were visually checked in the Beam theme.

### 0.7.3 (Compact titlebar and current-day analytics)

Release measurement using the same isolated benchmark procedure. Idle remained at 0.0% CPU and 16–17 MB physical memory. The menu-bar timer averaged 1.5% CPU at 17 MB, and the compact timer window averaged 1.7% CPU at 32 MB. The native titlebar layout check measured a 2 pt top inset and 16 pt clearance beside the traffic-light controls. Calendar selection tests cover current-week to Day, return to the current period and retention of historical selections.

### 0.7.4 (Centered brand and phase accents)

The native layout benchmark during both short and long breaks measured a 0.25 pt horizontal center offset and a 1 pt row offset alongside the native window controls. Idle used 16 MB physical memory and 0.0% CPU; a running short break used 17–18 MB and 1.2–1.4% CPU (1.3% average). Both ran in accessory mode using isolated preferences.

### 0.7.5 (Full-screen menu-bar popover)

The native popover is configured to join all Spaces and other applications' full-screen Spaces. It closes when the active Space changes and reopens without activating the full Luma application. The same-process diagnostic confirmed that both the pre-transition and full-screen popovers were in their active Space, with the original 0.5 pt gap to the status item. All 37 tests passed. Idle used 17 MB and 0.0% CPU. The running menu-bar timer used 18 MB and averaged 1.5% CPU.

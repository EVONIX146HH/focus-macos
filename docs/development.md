# Luma macOS development guide

[Back to README](../README.md)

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

Run `bash Scripts/build-release.sh dist` from the repository root to test, build and package a universal application as DMG and ZIP in the requested output directory. The script checks app signatures and both architectures, verifies the disk image, extracts the ZIP for verification, and generates SHA-256 checksums. A version tag such as `v0.8.0` triggers the release workflow, which requires the tag version to match the app's bundle version and uploads the verified files to GitHub Releases.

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
- `Focus/Core/Export`: CSV encoding and period breakdowns.
- `Focus/Core/Widgets` and `Focus/Features/Widgets`: a small timer/productivity snapshot, validated widget routes, transition-driven updates and the shared widget layouts.
- `Focus/WidgetExtension`: the embedded WidgetKit extension for small and medium sizes.
- `Focus/Features/Settings`: themed settings panels with native controls, tabs and shortcut recorder.
- `Focus/DesignSystem`: reusable Aurora gradients and timer controls.
- `Focus/Resources`: English and Russian localization resources.
- `Tests`: deterministic timer, SQLite and analytics tests, including interval recovery, archived projects, period boundaries, daylight-saving transitions and schema migration.

There is one periodic display timer while a session is running and none while it is ready or paused. Closing the popover, timer window or analytics window releases its view hierarchy and associated chart data. When the Mac sleeps or the app is quit normally, the active session is paused and its remaining time is saved. An interrupted process recovers as paused from its last checkpoint.

### Local SQLite data

The database is stored at `~/Library/Application Support/Focus/focus.sqlite3`. Projects, focus sessions, actual active segments and a timer checkpoint are stored in the versioned schema. Active segments are persisted on pause, skip, reset, sleep, quit or completion (including manual Flow completion); the checkpoint is also saved at start and resume. Time on a break or pause is never added to focus history. The display tick performs no database writes. Archived projects retain their historical session links.

Schema v2 added a date-range index. Schema v3 added the session mode, defaulting existing records to Pomodoro. Schema v4 adds project tasks and optional task links to sessions. Both migrations preserve previous records. Analytics aggregates confirmed focus segments, including saved work in a paused session, with exact elapsed durations split across calendar boundaries. The annual heatmap follows the selected date's year and clicking a day switches to its daily report. The currently running portion is included once it is checkpointed as a confirmed segment (pause, completion or early end). No analytics queries or chart updates occur on display ticks. All-time daily streak totals are queried when Insights or widget activity require them, and aggregated by local calendar day without retaining the entire history.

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

This mode exits after rendering and does not access the user's data. Add `--benchmark-titlebar-report /tmp/luma-titlebar.txt` to `--benchmark-window` together with `--benchmark-render` to record the titlebar clearance from native window controls. `--benchmark-render` also accepts `--benchmark-window`, `--benchmark-popover`, `--benchmark-history`, `--benchmark-analytics --benchmark-insights-view`, and `--benchmark-widgets` for checking layout dimensions and simple controls; native visual-effect layers may not appear in the resulting PNG. Use `--benchmark-render-size 1100x960` to capture a larger isolated workspace.

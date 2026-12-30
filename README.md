<p align="right"><strong>English</strong> · <a href="README.ru.md">Русский</a></p>

<p align="center">
  <img src="docs/logo.png" alt="Luma logo" width="132" />
</p>
<h1 align="center">Luma</h1>
<p align="center">A calm, lightweight focus timer for macOS and Windows.</p>
<p align="center">
  <a href="https://github.com/ch3rusha/luma/releases/tag/v0.8.0"><strong>Download for macOS 0.8.0</strong></a>
  · <a href="https://github.com/ch3rusha/luma/releases/tag/windows-v1.0.0"><strong>Download for Windows 1.0.0</strong></a>
</p>

Luma is a native Pomodoro and Flow timer with project tracking and personal productivity analytics. On macOS, Luma lives in the menu bar and opens a full workspace when you need it. Sessions, goals, projects, and preferences are stored locally, with no account required.

## Download

| Platform | Latest release | Installer | Alternative |
| :--- | :--- | :--- | :--- |
| macOS 26+ · Apple Silicon & Intel | [0.8.0](https://github.com/ch3rusha/luma/releases/tag/v0.8.0) | [DMG](https://github.com/ch3rusha/luma/releases/download/v0.8.0/Luma-0.8.0-macOS-universal.dmg) | [ZIP](https://github.com/ch3rusha/luma/releases/download/v0.8.0/Luma-0.8.0-macOS-universal.zip) |
| Windows 10 2004+ / 11 · x64 | [1.0.0](https://github.com/ch3rusha/luma/releases/tag/windows-v1.0.0) | [EXE](https://github.com/ch3rusha/luma/releases/download/windows-v1.0.0/Luma-1.0.0-Windows-x64-Setup.exe) | [ZIP](https://github.com/ch3rusha/luma/releases/download/windows-v1.0.0/Luma-1.0.0-Windows-x64.zip) |

For macOS, open the DMG, drag Luma into Applications, then launch it. Look for its timer in the menu bar. The macOS package contains both architectures and is ad-hoc signed; Apple notarization is pending. See [Apple's app-opening guidance](https://support.apple.com/en-us/102445) if macOS requires approval for this specific application.

The Windows installer is unsigned and has been verified on Windows 11 x64. Support for Windows 10 version 2004 and later is targeted but has not been verified. See the [Windows README](windows/README.md) for its dedicated feature list.

[All releases](https://github.com/ch3rusha/luma/releases)

## What's new in 0.8.0 for macOS

- Daily and weekly focus goals, editable history, and manual session entry.
- Flow Mode stopwatch, project tasks, and built-in or custom Pomodoro presets.
- Minimal active timer with the current project, task, time, and controls.
- Crystal Insights with period comparisons, daily streaks, hourly and weekday activity, mode and outcome breakdowns, and goal statistics.
- CSV exports for history and analytics, plus multi-page PDF reports with charts.
- Four small and medium widget layouts for the timer and daily productivity, available in the interactive **Widget preview**.
- Responsive analytics with aligned navigation, adaptive graphs, and a resizable annual activity heatmap.

## Screenshots

<p align="center">
  <img src="docs/screenshots/focus-timer-ready.png" alt="Luma timer ready for a project task" width="410" />
  <img src="docs/screenshots/focus-timer-running.png" alt="Minimal active focus timer" width="410" />
</p>
<p align="center"><sub>Ready Pomodoro timer and minimal active session in Solar Dark</sub></p>

### Crystal analytics

<img src="docs/screenshots/analytics-solar.png" alt="Weekly Crystal overview with project totals and period comparisons" width="950" />

<img src="docs/screenshots/analytics-insights.png" alt="Crystal Insights with streaks, hourly and weekday charts, and session breakdowns" width="950" />

### Widgets

<p align="center">
  <img src="docs/screenshots/widget-preview-solar.png" alt="Preview of small and medium timer and productivity widgets" width="580" />
</p>

The **Luma → Widget preview** menu opens the four interactive layouts using live app data. Native WidgetKit extension code is included, but macOS 27 rejected its descriptor with the current ad-hoc signature. Desktop and Notification Center installation remains pending validation with an Apple development signature. The in-app preview and its timer commands have been tested.

### History and settings

<img src="docs/screenshots/history-solar.png" alt="Editable session history with project and task filtering and CSV export" width="950" />

<img src="docs/screenshots/settings-solar.png" alt="Solar, Prism, and Beam themes and appearance preferences" width="950" />

All screenshots use isolated demonstration data in Solar Dark. Theme and appearance are configurable in Luma.

## Features on macOS

| Focus | Organization | Insights |
| :--- | :--- | :--- |
| Pomodoro and Flow Mode | Projects and tasks | Day, week, month, year |
| Adjustable intervals and presets | Daily and weekly goals | Comparisons and streaks |
| Pause, resume, reset, skip | Editable history and manual entries | Activity heatmap and rhythm charts |
| Native completion sounds and notifications | Reversible project archiving | CSV and PDF export |

- **Personalization.** Solar, Prism, and Beam themes, with System, Light, or Dark appearance and English or Russian localization.
- **Native integration.** Menu-bar timer, configurable global shortcuts, launch at login, pause on sleep, and full-screen Spaces support.
- **Local data.** SQLite-backed session tracking, transactional checkpoints, and recovery after interruption.
- **Widget preview.** Live countdown or Flow time, selected project and task, goal progress, seven-day activity, and active-day streaks.

## Getting started

1. Open Luma from the menu bar and select a project or task.
2. Choose Pomodoro or Flow, and start a focus session.
3. Set goals in Settings and review time, activity, and trends in Analytics.
4. Open History to edit recorded sessions or add missed work. Use the export icon in History or Analytics to save a report.

Language can be changed in **Settings → General → Language** without restarting Luma.

## Build from source

**macOS:** Xcode 26+ and macOS 26+. Open `Focus.xcodeproj`, select the **Focus** scheme, then Run. The project includes the WidgetKit extension and an isolated Core test target.

```sh
xcodebuild -project Focus.xcodeproj -scheme Focus -destination 'platform=macOS' test
bash Scripts/build-release.sh dist 0.8.0
```

The packaging script produces a verified universal DMG, ZIP, and SHA-256 checksums. GitHub Actions publishes these assets when the matching version tag is pushed. The Windows application is a separate native Rust project in [`windows/`](windows/README.md).

### Local data and privacy

The macOS database is located at `~/Library/Application Support/Focus/focus.sqlite3`. The widget extension receives a small, read-only snapshot of current timer and productivity state, while session history and preferences remain managed by Luma. No account or network service is required for daily use.

## Documentation

- [macOS development, architecture, and release guide](docs/development.md)
- [Historical performance measurements and release validation](docs/performance.md)
- [Windows version](windows/README.md)
- [Release notes for 0.8.0](docs/releases/v0.8.0.md)

## Roadmap

- Native widget distribution and signing validation.
- Additional productivity improvements based on real usage.

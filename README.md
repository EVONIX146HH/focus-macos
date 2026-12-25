# Focus

A lightweight native Pomodoro timer for macOS. Focus is built with Swift, AppKit and SwiftUI, with an emphasis on a small footprint and a calm, minimal interface.

## Features

- 25/5/15-minute Pomodoro intervals, with a long break after four completed focus sessions.
- Start, pause, resume, reset, skip, and select an interval before starting.
- An Aurora timer window and compact menu-bar popover with native Liquid Glass controls.
- A color-coded countdown in the system menu bar (purple for focus, teal for breaks).
- English (default), Russian and system-language options. Change languages in the globe menu without restarting.
- Automatic light and dark appearance, pause when the Mac goes to sleep, and local timer checkpoint recovery.
- Shared project selection in the menu-bar popover and the main window, with project creation, editing, colors and reversible archiving.
- A local SQLite history of completed and ended-early focus sessions, including sessions without a project and their actual active durations.
- Crystal analytics for day, week, month and year, with project breakdowns, period navigation and an interactive annual activity heatmap.
- A regular macOS application with a Dock icon, keyboard window shortcuts and a timer window that opens on launch. Closing windows keeps the countdown available in the menu bar.
- No third-party dependencies.

## Getting started

Requires macOS 26+ and Xcode 26+.

Open `Focus.xcodeproj`, select the **Focus** scheme, then click Run. The Aurora timer window opens automatically. Click the countdown in the menu bar for compact controls.

Build and test from a terminal:

```sh
xcodebuild -project Focus.xcodeproj -scheme Focus -configuration Release -destination 'platform=macOS' -derivedDataPath DerivedData build
xcodebuild -project Focus.xcodeproj -scheme Focus -destination 'platform=macOS' -derivedDataPath DerivedData test
```

Choose a project from the project pill before starting a focus session. **New Project…** creates a project; **Manage Projects** edits, archives or restores it. During a focus session the project remains fixed, including during pauses. You can change projects during a break or after ending the current session.

The history button (clock with circular arrow) opens the saved focus-session list. Completed and ended-early sessions appear there; break time and paused time are excluded.

Open **Analytics** (bar chart icon) from either the timer window or the menu-bar popover. Choose Day, Week, Month or Year, navigate periods, select a project from the sidebar, or click a day on the yearly heatmap. The Window menu also provides Timer (⌘1), Analytics (⌘2) and History (⌘3).

Run the built application without Xcode. You can copy `Focus.app` to your Applications folder and launch it from Finder or Spotlight:

```sh
open DerivedData/Build/Products/Release/Focus.app
```

## Architecture

- `Focus/Core/Timer`: pure timer state machine using monotonic time and actual focus-segment tracking.
- `Focus/Core/Storage`: one local SQLite connection, versioned schema, project/session models and transactional timer checkpoints.
- `Focus/Core/Analytics`: calendar-aware, project-filtered aggregation of confirmed active segments.
- `Focus/App`: application lifecycle, shared timer/project controller and language settings.
- `Focus/Features/MenuBar`: a fixed-width AppKit status item and on-demand SwiftUI popover.
- `Focus/Features/MainWindow`: a lazily created native window that shares the menu-bar timer.
- `Focus/Features/Projects`: shared project picker and native project editor.
- `Focus/Features/History`: history window, queried on demand when opened or when a session changes.
- `Focus/Features/Analytics`: on-demand Crystal dashboard using Swift Charts and a lightweight Canvas heatmap.
- `Focus/DesignSystem`: reusable Aurora gradients and timer controls.
- `Focus/Resources`: English and Russian localization resources.
- `Tests`: deterministic timer, SQLite and analytics tests, including interval recovery, archived projects, period boundaries, daylight-saving transitions and schema migration.

There is one periodic display timer while a session is running and none while it is ready or paused. Closing the popover, timer window or analytics window releases its view hierarchy and associated chart data. When the Mac sleeps or the app is quit normally, the active session is paused and its remaining time is saved. An interrupted process recovers as paused from its last checkpoint.

### Local SQLite data

The database is stored at `~/Library/Application Support/Focus/focus.sqlite3`. Projects, focus sessions, actual active segments and a timer checkpoint are stored in the versioned schema. Active segments are persisted on pause, skip, reset, sleep, quit or completion; the checkpoint is also saved at start and resume. Time on a break or pause is never added to focus history. The display tick performs no database writes. Archived projects retain their historical session links.

Schema v2 adds a date-range index to existing SQLite databases without replacing previous records. Analytics aggregates confirmed focus segments, including saved work in a paused session, with exact elapsed durations split across calendar boundaries. The annual heatmap follows the selected date's year and clicking a day switches to its daily report. The currently running portion is included once it is checkpointed as a confirmed segment (pause, completion or early end). No analytics queries or chart updates occur on display ticks.

Previous 0.1/0.2 timer checkpoints are migrated on first launch. History begins with newly recorded focus time because earlier releases did not record sessions. The session, segment and checkpoint commit atomically. If a transaction fails, Focus preserves the transition in memory, stops the timer and offers a retry rather than duplicating the session.

## Resource measurements

For repeatable Release measurements, launch with an isolated temporary SQLite database and no user settings:

```sh
open -n DerivedData/Build/Products/Release/Focus.app --args --benchmark-running
```

Use `--benchmark-idle` for the idle mode. Add `--benchmark-window` or `--benchmark-popover` to open the corresponding interface. `--benchmark-analytics` opens Crystal with representative fixture segments **only in its isolated test database**. Use Activity Monitor or `top -l 6 -s 2 -pid PID -stats pid,command,cpu,mem,threads,time,idlew` to measure the Focus process.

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

- Focus goals and additional calendar insights.
- User-configurable intervals, notifications and keyboard shortcuts.

## Русский

Focus — лёгкий нативный Pomodoro-таймер для macOS 26 и новее. Откройте `Focus.xcodeproj` в Xcode, запустите схему Focus и нажмите на таймер в строке меню. Через значок глобуса можно выбрать английский, русский или системный язык. Выберите проект перед запуском таймера. Проекты и история сессий сохраняются в локальной SQLite-базе. Кнопка с диаграммой открывает аналитику Crystal за день, неделю, месяц и год, с разбивкой по проектам и картой активности. Приложение запускается обычным способом из папки Applications.

# Historical performance and release validation

[Back to README](../README.md)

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

### 0.8.0

The macOS release includes goals, editable history, Flow Mode, project tasks, presets, expanded analytics, exports and widget previews. The 59 deterministic tests passed. New CPU and memory measurements have not been collected for this release.

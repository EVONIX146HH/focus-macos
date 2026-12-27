# Windows 1.0.0 candidate verification

Status: local release candidate. Keep the GitHub release unpublished until the remaining desktop checks are complete.

## Verified on Windows 11

Test machine: Windows 11 Pro x64, build 26300. Inno Setup 6.7.4 and native Rust/MSVC build.

| Check | Result |
| --- | --- |
| Rust formatting and 27 automated tests | Passed |
| Timer lifecycle, projects, preferences, analytics, history, SQLite migration, failed writes and interrupted sessions | Passed |
| Independent timer and workspace, native rendering, window bounds, tab navigation, settings steppers, history row cache and minimize/restore | Passed |
| Solar, Prism and Beam with light/dark and English/Russian; minimum-size layouts | Passed on the test desktop |
| Layout calculation at 100%, 125%, 150% and 200% DPI | Passed automated calculation |
| Actual global keyboard shortcut and duplicate shortcut rejection | Passed (Ctrl+Alt+Shift+F9 on the test desktop) |
| Tray icon and duplicate instance activation | Passed |
| Windows Run startup registration | Temporary registry write, read and removal passed |
| Sleep/resume and end-session messages, database reopen, preferences and confirmed focus time | Passed through Win32 message simulation |
| Notification and two completion sounds | Windows accepted requests; notification display and audible playback require confirmation |
| x64 installer and portable ZIP | Built, executable metadata and checksums verified, self-check passed |
| Install 0.1.1, update to 1.0.0, installed executable self-check and uninstall | Passed with a separate installer identity on this machine |

The system diagnostic and resource benchmarks operate without personal project data. The installer check used an isolated installation, and the previous 0.1.1 installation remained present and running afterwards.

## Resource measurements

Windows 11 x64, release executable of 2,600,960 bytes. Each mode used an isolated database, three seconds of warm-up and ten seconds of measurement. CPU is expressed as a percentage of one logical core. Movement was generated at about 30 steps per second without resizing the window.

| Mode | CPU (%) | Working set (MiB) | Private memory (MiB) |
| --- | ---: | ---: | ---: |
| Idle tray | 0.00 | 11.68 | 1.89 |
| Running tray | 0.00 | 11.73 | 1.93 |
| Idle timer | 0.16 | 45.09 | 54.41 |
| Running timer | 0.00 | 45.62 | 55.10 |
| Timer and Analytics | 0.16 | 53.01 | 75.89 |
| History | 0.00 | 18.66 | 3.05 |
| Settings | 0.00 | 17.60 | 2.76 |
| History moving | 0.31 | 18.68 | 3.09 |
| Settings moving | 0.16 | 17.60 | 2.76 |

All modes used one process. An earlier measurement recorded 73.10% of one core in History and 8.59% in Settings. Those spikes did not recur in four targeted checks or the repeated full run of the same original build. The follow-up changes eliminated unnecessary scroll-thumb invalidations, settings rebuilds on unchanged activation, and drawing rounded shapes outside the paint region. The release self-check also exercises the unchanged-scroll and activation paths. The original transient spike's cause remains unconfirmed.

## Remaining before stable publication

- Run the release and installer checks on Windows 10 x64, and inspect rendering and monitor changes on a real high-DPI or multi-monitor desktop.
- Confirm installation and update using the production installer identity on a clean or disposable Windows profile, including existing SQLite data and startup registration.
- Confirm actual notification display and system audio playback with Windows notification settings enabled.
- Test physical sleep/resume, sign out, restart, and launch at login. Win32 message handling and database recovery have already been exercised.

The release assets are unsigned. The workflow can prepare a draft with stable release metadata once verification is complete.

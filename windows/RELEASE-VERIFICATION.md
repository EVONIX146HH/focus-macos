# Windows 1.0.0 release verification

Status: verified for stable publication on Windows 11 x64. All checks in the agreed release scope passed.

## Verified on Windows 11

Test machine: Windows 11 Pro x64, build 26300. Inno Setup 6.7.4 and native Rust/MSVC build.

| Check | Result |
| --- | --- |
| Rust formatting and 27 automated tests | Passed |
| Timer lifecycle, projects, preferences, analytics, history, SQLite migration, failed writes and interrupted sessions | Passed |
| Independent timer and workspace, native rendering, window bounds, tab navigation, settings steppers, history row cache and minimize/restore | Passed |
| Solar, Prism and Beam with light/dark and English/Russian; minimum-size layouts | Passed on the test desktop (125% DPI) |
| Layout calculation at 100%, 125%, 150% and 200% DPI | Passed automated calculation |
| Actual global keyboard shortcut and duplicate shortcut rejection | Passed (Ctrl+Alt+Shift+F9 on the test desktop) |
| Tray icon and duplicate instance activation | Passed |
| Windows Run startup registration | Temporary registry write, read and removal passed; production Settings toggle returned Registered and the installed command matched |
| Sleep/resume and end-session messages, database reopen, preferences and confirmed focus time | Passed through Win32 message simulation |
| Notification and two completion sounds | Windows accepted requests; the tester confirmed the actual notification and both sounds |
| x64 installer and portable ZIP | Built, executable metadata and checksums verified, self-check passed |
| Install 0.1.1, update to 1.0.0, installed executable self-check and uninstall | Passed with a separate installer identity on this machine |
| Upgrade existing installation using production installer identity | Passed; registered 1.0.0, executable hash matched, database preserved byte for byte before launch, previous paused timer restored |
| Physical sleep/resume on Windows 11 | Passed; Kernel-Power events 42 and 107, Power-Troubleshooter event 1, same test process and session, 1419.1375 seconds remaining on both post-resume reads, SQLite integrity OK |
| Actual system restart, startup at login and timer recovery | Passed; new Windows boot, process started with the production `--autostart` command in the notification area; active isolated session checkpoint restored paused with 1367.2856 seconds remaining |
| Actual focus history after restart | Passed; the resumed isolated session recorded exactly 132.7144072 seconds in one ended-early session, with the segment sum matching and SQLite integrity OK |
| Personal data and startup setting after verification | Passed; personal paused checkpoint and project/history counts unchanged; original disabled startup restored and normal 1.0.0 relaunched |

The system diagnostic and resource benchmarks operate without personal project data. The isolated installer check left the existing 0.1.1 installation intact. A subsequent authorized production upgrade preserved the existing database and retained a verified backup before replacing the executable.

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

## Verification scope

Windows 10 testing was excluded from the release verification scope by the maintainer. The Windows 11 test machine has one display at 125% scaling. Multiple physical monitors were unavailable; layout calculations at other DPI scales passed. Restart exercised the actual end-session and login path. A separate sign-out-only cycle was not performed. The durable local power verification artifacts are in `dist/power-verification`.

The release assets are unsigned. The maintainer approved stable publication for Windows 11.

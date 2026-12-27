## Luma for Windows

Luma 1.0.0 is the first stable Windows release, with a macOS-inspired compact timer and independent workspace.

- Ordinary launch opens the timer immediately and shows Luma in the Windows taskbar.
- The compact timer uses a centered brand, phase selector, large countdown, project picker and icon-based navigation.
- Crystal analytics, history and settings open in a separate workspace and share the running timer.
- History uses themed rows and scrolling, with cached rendering for smoother window movement.
- Settings uses themed interval steppers and buffered controls for smoother tab changes.
- History and Settings avoid redundant redraws during scrolling, activation and window movement.
- The workspace adapts to screen size and DPI. Minimizing or leaving a page releases its render resources when appropriate.
- Projects, local SQLite history, themes, notifications, sounds, global shortcuts and launch at login remain available. Startup status now correctly recognizes the saved Run entry.

### Installation

1. Download the Windows x64 Setup executable and run it.
2. Install Luma for the current user, then launch it from the Start menu.
3. Use the timer's top-right icons to open analytics, history or settings. The notification-area icon provides background controls.

The ZIP is a portable alternative containing the same executable. SHA-256 checksums are provided for both downloads.

Verified on Windows 11 x64. The installer also targets Windows 10 version 2004 and later, whose compatibility was outside the verification scope for this release. The installer does not require administrator privileges. It preserves projects, history and preferences in the local Luma data directory when the program is uninstalled.

This release passed 27 automated tests and desktop verification on Windows 11, including actual notifications and sounds, global shortcuts, startup at login, physical sleep and restart, restoration of confirmed focus time, and upgrade from 0.1.1 with existing SQLite data preserved. The Windows x64 packages are unsigned.

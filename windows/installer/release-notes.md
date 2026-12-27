## Luma for Windows

Luma 0.1.1 brings the macOS-inspired compact timer and unified workspace to the Windows preview.

- Ordinary launch opens the timer immediately and shows Luma in the Windows taskbar.
- The compact timer uses a centered brand, phase selector, large countdown, project picker and icon-based navigation.
- Crystal analytics, history and settings open in the same window and share the running timer.
- The workspace adapts to screen size and DPI. Minimizing or leaving a page releases its render resources when appropriate.
- Projects, local SQLite history, themes, notifications, sounds, global shortcuts and launch at login remain available.

### Installation

1. Download the Windows x64 Setup executable and run it.
2. Install Luma for the current user, then launch it from the Start menu.
3. Use the timer's top-right icons to open analytics, history or settings. The notification-area icon provides background controls.

The ZIP is a portable alternative containing the same executable. SHA-256 checksums are provided for both downloads.

Requires Windows 10 version 2004 or later on an x64-compatible system. The installer does not require administrator privileges. It preserves projects, history and preferences in the local Luma data directory when the program is uninstalled.

The native Windows x64 build passed 26 automated tests, workspace navigation and rendering checks, minimize/restore checks, and installation and uninstallation verification. This is an unsigned preview build. Manual desktop and system integration testing will continue before a stable release.

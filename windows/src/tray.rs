use crate::ui::tr;
use crate::workspace::{self, Page};
use luma_windows::analytics::{AnalyticsSegment, Range};
use luma_windows::controller::Controller;
use luma_windows::preferences::{
    Notifications, Preferences, Shortcut, ShortcutAction, MOD_ALT, MOD_CTRL, MOD_SHIFT,
};
use luma_windows::sessions::{
    HistoryEntry, Project, ProjectColor, Segment, Session, SessionStatus,
};
use luma_windows::storage::{Result as StorageResult, Store, StoredState};
use luma_windows::timer::{Phase, RunState, Snapshot, Timer};
use std::cell::{Cell, RefCell};
use std::io;
use std::mem::{size_of, zeroed};
use std::ptr::{null, null_mut};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use uuid::Uuid;
use windows_sys::Win32::Foundation::{
    CloseHandle, GetLastError, ERROR_ALREADY_EXISTS, HANDLE, HWND, LPARAM, LRESULT, POINT, WPARAM,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::System::Threading::CreateMutexW;
use windows_sys::Win32::UI::HiDpi::{
    SetProcessDpiAwarenessContext, DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2,
};
use windows_sys::Win32::UI::Shell::{
    Shell_NotifyIconW, NIF_ICON, NIF_MESSAGE, NIF_TIP, NIM_ADD, NIM_DELETE, NIM_MODIFY,
    NIN_BALLOONSHOW, NOTIFYICONDATAW,
};
use windows_sys::Win32::UI::WindowsAndMessaging::*;

const TRAY_MESSAGE: u32 = WM_APP + 1;
const OPEN_MESSAGE: u32 = WM_APP + 2;
const COMPLETION_TIMER: usize = 1;
const TOGGLE: usize = 1;
const RESET: usize = 2;
const SKIP: usize = 3;
const FOCUS: usize = 4;
const SHORT_BREAK: usize = 5;
const LONG_BREAK: usize = 6;
const EXIT: usize = 7;
const OPEN: usize = 8;
const PROJECTS: usize = 9;
const HISTORY: usize = 10;
const RETRY: usize = 11;
const ANALYTICS: usize = 12;
const SETTINGS: usize = 13;
const TRAY_CLASS: &str = "LumaTrayWindow";
const BENCHMARK_TRAY_CLASS: &str = "LumaBenchmarkTrayWindow";
const VERIFICATION_TRAY_CLASS: &str = "LumaVerificationTrayWindow";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Action {
    Toggle,
    Reset,
    Skip,
    Select(Phase),
    Projects,
    History,
    Analytics,
    Settings,
    Retry,
}

struct App {
    origin: Instant,
    controller: Controller,
    benchmark: bool,
}

impl App {
    fn snapshot(&self) -> Snapshot {
        self.controller.snapshot(self.origin.elapsed())
    }
}

thread_local! {
    static APP: RefCell<Option<App>> = const { RefCell::new(None) };
    static TASKBAR_CREATED: Cell<u32> = const { Cell::new(0) };
    static TRAY_WINDOW: Cell<HWND> = const { Cell::new(null_mut()) };
    static TRAY_AVAILABLE: Cell<bool> = const { Cell::new(false) };
    static TRAY_ICON: Cell<Option<(u32,u32,HICON)>> = const { Cell::new(None) };
}

pub(crate) fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(Some(0)).collect()
}

fn with_app<T>(read: impl FnOnce(&App) -> T) -> T {
    APP.with(|app| read(app.borrow().as_ref().expect("Luma controller initialized")))
}

fn wall_now() -> f64 {
    match SystemTime::now().duration_since(UNIX_EPOCH) {
        Ok(duration) => duration.as_secs_f64(),
        Err(error) => -error.duration().as_secs_f64(),
    }
}

fn change<T>(
    operation: impl FnOnce(&mut Controller, Duration, f64) -> StorageResult<T>,
) -> StorageResult<T> {
    let (result, completion, benchmark) = APP.with(|app| {
        let mut app = app.borrow_mut();
        let app = app.as_mut().expect("Luma controller initialized");
        let now = app.origin.elapsed();
        let result = operation(&mut app.controller, now, wall_now());
        (result, app.controller.take_completion(), app.benchmark)
    });
    if let Some((phase, notifications)) = completion {
        if !benchmark {
            interval_finished(phase, notifications);
        }
    }
    result
}

fn interval_finished(phase: Phase, notifications: Notifications) {
    use crate::ui::tr;
    if notifications.sound {
        crate::system::play_sound(phase);
    }
    if notifications.includes(phase) {
        let (title, body) = if phase == Phase::Focus {
            ("Focus completed", "Time for a break.")
        } else {
            ("Break completed", "Ready for another focus session.")
        };
        crate::system::notify(TRAY_WINDOW.with(Cell::get), tr(title), tr(body));
    }
}

struct AppMutex(HANDLE);
impl Drop for AppMutex {
    fn drop(&mut self) {
        unsafe {
            CloseHandle(self.0);
        }
    }
}

fn acquire_instance(quiet: bool) -> io::Result<Option<AppMutex>> {
    acquire_instance_for(quiet, "Local\\LumaWindows", TRAY_CLASS)
}

fn acquire_instance_for(quiet: bool, mutex: &str, class: &str) -> io::Result<Option<AppMutex>> {
    unsafe {
        let handle = CreateMutexW(null(), 0, wide(mutex).as_ptr());
        if handle.is_null() {
            return Err(io::Error::last_os_error());
        }
        let existed = GetLastError() == ERROR_ALREADY_EXISTS;
        let lock = AppMutex(handle);
        if existed {
            let existing = FindWindowW(wide(class).as_ptr(), null());
            if !quiet && !existing.is_null() {
                PostMessageW(existing, OPEN_MESSAGE, 0, 0);
            }
            return Ok(None);
        }
        Ok(Some(lock))
    }
}

pub fn show_error(message: &str) {
    unsafe {
        MessageBoxW(
            null_mut(),
            wide(tr(message)).as_ptr(),
            wide("Luma").as_ptr(),
            MB_OK | MB_ICONERROR,
        );
    }
}

pub fn run() -> io::Result<()> {
    let benchmark_running = std::env::args_os().any(|argument| argument == "--benchmark-running");
    let benchmark_window = std::env::args_os().any(|argument| argument == "--benchmark-window");
    let benchmark_analytics =
        std::env::args_os().any(|argument| argument == "--benchmark-analytics");
    let benchmark_settings = std::env::args_os().any(|argument| argument == "--benchmark-settings");
    let benchmark_history = std::env::args_os().any(|argument| argument == "--benchmark-history");
    let autostart = std::env::args_os().any(|argument| argument == "--autostart");
    let benchmark = benchmark_running
        || benchmark_window
        || benchmark_analytics
        || benchmark_settings
        || benchmark_history
        || std::env::args_os().any(|argument| argument == "--benchmark-idle");
    let _instance = if benchmark {
        None
    } else {
        let Some(instance) = acquire_instance(autostart)? else {
            return Ok(());
        };
        Some(instance)
    };
    let mut store = if benchmark {
        Store::memory()
    } else {
        let mut directory = std::path::PathBuf::from(
            std::env::var_os("LOCALAPPDATA")
                .ok_or_else(|| io::Error::other("LOCALAPPDATA is unavailable"))?,
        );
        directory.push("Luma");
        std::fs::create_dir_all(&directory)?;
        Store::open(directory.join("focus.sqlite3"))
    }
    .map_err(io::Error::other)?;
    if benchmark_analytics || benchmark_history {
        seed_analytics_benchmark(&mut store).map_err(io::Error::other)?;
    }
    let controller = Controller::new(store).map_err(io::Error::other)?;
    crate::ui::apply(controller.preferences());
    APP.with(|app| {
        *app.borrow_mut() = Some(App {
            origin: Instant::now(),
            controller,
            benchmark,
        })
    });
    if benchmark_running {
        change(|controller, now, wall| controller.toggle(now, wall)).map_err(io::Error::other)?;
    }

    // The hidden top-level window receives tray, timer and power messages.
    unsafe {
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        let window = create_tray_window(if benchmark {
            BENCHMARK_TRAY_CLASS
        } else {
            TRAY_CLASS
        })?;
        update_icon(window, NIM_ADD);
        if !benchmark {
            crate::hotkeys::configure(window, &preferences().shortcuts);
        }
        schedule_completion(window);
        if benchmark_window || (!benchmark && (!autostart || !has_tray_icon())) {
            if let Err(error) = workspace::show(Page::Timer) {
                DestroyWindow(window);
                return Err(error);
            }
        }
        if benchmark_analytics {
            perform(Action::Analytics);
        }
        if benchmark_settings {
            perform(Action::Settings);
        }
        if benchmark_history {
            perform(Action::History);
        }

        let mut message: MSG = zeroed();
        loop {
            match GetMessageW(&mut message, null_mut(), 0, 0) {
                -1 => {
                    DestroyWindow(window);
                    return Err(io::Error::last_os_error());
                }
                0 => return Ok(()),
                _ => {
                    if !crate::projects::handle_message(&mut message)
                        && !workspace::handle_message(&mut message)
                        && !crate::settings::handle_message(&mut message)
                    {
                        TranslateMessage(&message);
                        DispatchMessageW(&message);
                    }
                }
            }
        }
    }
}

unsafe fn create_tray_window(class_name: &str) -> io::Result<HWND> {
    let instance = GetModuleHandleW(null());
    if instance.is_null() {
        return Err(io::Error::last_os_error());
    }
    let class_name = wide(class_name);
    let class = WNDCLASSW {
        lpfnWndProc: Some(window_proc),
        hInstance: instance,
        lpszClassName: class_name.as_ptr(),
        ..zeroed()
    };
    if RegisterClassW(&class) == 0 {
        return Err(io::Error::last_os_error());
    }
    TASKBAR_CREATED
        .with(|message| message.set(RegisterWindowMessageW(wide("TaskbarCreated").as_ptr())));
    let window = CreateWindowExW(
        0,
        class_name.as_ptr(),
        wide("Luma").as_ptr(),
        0,
        0,
        0,
        0,
        0,
        null_mut(),
        null_mut(),
        instance,
        null(),
    );
    if window.is_null() {
        return Err(io::Error::last_os_error());
    }
    TRAY_WINDOW.with(|handle| handle.set(window));
    Ok(window)
}

/// Representative fixture only for the explicit, in-memory benchmark mode.
fn seed_analytics_benchmark(store: &mut Store) -> StorageResult<()> {
    use chrono::{Days, Local, TimeZone};
    let now = Local::now();
    let today = now.date_naive();
    let mut projects = Vec::new();
    for (name, color) in [
        ("Development", ProjectColor::Purple),
        ("Study", ProjectColor::Teal),
        ("Writing", ProjectColor::Blue),
    ] {
        let project = Project {
            id: Uuid::new_v4(),
            name: name.to_owned(),
            color,
            created_at: now.timestamp() as f64 - 150.0 * 86400.0,
            archived_at: None,
        };
        store.save_project(&project, None)?;
        projects.push(project.id);
    }
    let state = StoredState {
        checkpoint: Timer::default().checkpoint(Duration::ZERO),
        selected_project_id: projects.first().copied(),
        active_session: None,
        active_segment: None,
    };
    for offset in 0..120u64 {
        if offset % 7 == 3 || offset % 11 == 5 {
            continue;
        }
        let Some(day) = today.checked_sub_days(Days::new(offset)) else {
            continue;
        };
        for slot in 0..(offset % 5 + 1) {
            let Some(local) = day.and_hms_opt(8 + slot as u32 * 2, 0, 0) else {
                continue;
            };
            let Some(start) = Local.from_local_datetime(&local).earliest() else {
                continue;
            };
            let duration = [900.0, 1200.0, 1500.0][((offset + slot) % 3) as usize];
            let started_at = start.timestamp() as f64;
            let ended_at = started_at + duration;
            if ended_at > now.timestamp() as f64 {
                continue;
            }
            let session_id = Uuid::new_v4();
            let session = Session {
                id: session_id,
                project_id: Some(projects[((offset + slot) % 3) as usize]),
                started_at,
                planned_duration: 1500.0,
                actual_duration: duration,
                ended_at: Some(ended_at),
                status: if duration == 1500.0 {
                    SessionStatus::Completed
                } else {
                    SessionStatus::EndedEarly
                },
            };
            let segment = Segment {
                id: Uuid::new_v4(),
                session_id,
                started_at,
                ended_at,
                actual_duration: duration,
            };
            store.save_timer(&state, Some(&session), Some(&segment))?;
        }
    }
    store.save_timer(&state, None, None)?;
    Ok(())
}

/// Smoke check for the packaged native executable. The fixture never
/// accesses the user's personal database or modifies Windows settings.
pub fn verify_release() -> StorageResult<()> {
    crate::system::verify_resources()?;
    unsafe {
        use windows::Win32::Graphics::Direct2D::{
            D2D1CreateFactory, ID2D1Factory, D2D1_FACTORY_TYPE_SINGLE_THREADED,
        };
        use windows::Win32::Graphics::DirectWrite::{
            DWriteCreateFactory, IDWriteFactory, DWRITE_FACTORY_TYPE_SHARED,
        };
        let _: ID2D1Factory = D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, None)?;
        let _: IDWriteFactory = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED)?;
        let icon = crate::system::themed_icon(0x211a2d, 0xffbd83);
        if icon.is_null() {
            return Err(io::Error::other("Could not create the native icon").into());
        }
        DestroyIcon(icon);
    }
    let mut controller = Controller::new(Store::memory()?)?;
    let start = 1_700_000_000.0;
    let project = controller.create_project(
        "Release verification",
        ProjectColor::Teal,
        Duration::ZERO,
        start,
    )?;
    let mut preferences = controller.preferences().clone();
    preferences.intervals.focus_minutes = 1;
    controller.update_preferences(preferences, Duration::ZERO, start)?;
    controller.toggle(Duration::ZERO, start)?;
    controller.finish_if_due(Duration::from_secs(60), start + 60.0)?;
    let history = controller.history(10)?;
    let segments = controller.analytics_segments(Range {
        start: start - 1.0,
        end: start + 120.0,
    })?;
    if history.len() != 1
        || history[0].session.project_id != Some(project)
        || history[0].session.actual_duration != 60.0
        || segments.len() != 1
        || segments[0].actual_duration != 60.0
    {
        return Err(io::Error::other("Timer and SQLite verification failed").into());
    }
    let mut store = Store::memory()?;
    seed_analytics_benchmark(&mut store)?;
    let controller = Controller::new(store)?;
    crate::ui::apply(controller.preferences());
    APP.with(|app| {
        *app.borrow_mut() = Some(App {
            origin: Instant::now(),
            controller,
            benchmark: true,
        });
    });
    let result = workspace::verify();
    workspace::close();
    APP.with(|app| {
        app.borrow_mut().take();
    });
    result?;
    Ok(())
}

struct VerificationDatabase(std::path::PathBuf);

impl Drop for VerificationDatabase {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.0);
    }
}

/// Explicit interactive system check uses its own database, tray class, mutex,
/// and startup value. It exercises the real Win32 entry points on this machine.
pub fn verify_system(expect_hotkey: bool) -> StorageResult<String> {
    let database = VerificationDatabase(
        std::env::temp_dir().join(format!("luma-system-{}.sqlite3", Uuid::new_v4())),
    );
    let controller = Controller::new(Store::open(&database.0)?)?;
    crate::ui::apply(controller.preferences());
    APP.with(|app| {
        *app.borrow_mut() = Some(App {
            origin: Instant::now(),
            controller,
            benchmark: false,
        })
    });
    let result = unsafe {
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        let window = create_tray_window(VERIFICATION_TRAY_CLASS)?;
        let result = verify_system_window(window, &database.0, expect_hotkey);
        if IsWindow(window) != 0 {
            DestroyWindow(window);
        }
        result
    };
    APP.with(|app| {
        app.borrow_mut().take();
    });
    result
}

unsafe fn verify_system_window(
    window: HWND,
    database: &std::path::Path,
    expect_hotkey: bool,
) -> StorageResult<String> {
    let mut report = vec!["Windows system integration".to_owned()];
    if !update_icon(window, NIM_ADD) {
        return Err(io::Error::other("Windows did not register the test tray icon").into());
    }
    report.push("Notification-area icon: registered".into());

    let mutex = format!("Local\\LumaWindowsVerification.{}", Uuid::new_v4());
    let _instance = acquire_instance_for(true, &mutex, VERIFICATION_TRAY_CLASS)?
        .ok_or_else(|| io::Error::other("Could not acquire isolated instance"))?;
    if acquire_instance_for(false, &mutex, VERIFICATION_TRAY_CLASS)?.is_some() {
        return Err(io::Error::other("Duplicate instance was admitted").into());
    }
    if !pump_verification_messages(Duration::from_secs(2), |message| {
        message.message == OPEN_MESSAGE
    }) || workspace::handle().is_null()
    {
        return Err(io::Error::other("Duplicate launch did not open the existing timer").into());
    }
    report.push("Single-instance mutex and existing-window activation: passed".into());

    crate::system::verify_autostart()?;
    report.push("Autostart: temporary Run entry written, validated and removed".into());

    let mut prefs = preferences();
    prefs.notifications.enabled = true;
    prefs.intervals.focus_minutes = 2;
    update_preferences(prefs)?;
    let project = change(|controller, now, wall| {
        controller.create_project("System verification", ProjectColor::Teal, now, wall)
    })?;

    let shortcut = (0x78..=0x7b)
        .map(|key| Shortcut {
            key,
            modifiers: MOD_CTRL | MOD_ALT | MOD_SHIFT,
        })
        .find(|shortcut| assign_shortcut(ShortcutAction::Toggle, Some(*shortcut), false).is_ok())
        .ok_or_else(|| io::Error::other("Could not register any verification hotkey"))?;
    if assign_shortcut(ShortcutAction::Reset, Some(shortcut), false).is_ok() {
        return Err(io::Error::other("Duplicate hotkey assignment was accepted").into());
    }
    let hotkey = crate::hotkeys::registered_id(ShortcutAction::Toggle)
        .ok_or_else(|| io::Error::other("Verification hotkey is not registered"))?;
    if expect_hotkey {
        SetWindowTextW(
            workspace::handle(),
            wide(&format!("Luma system check — {}", shortcut.display())).as_ptr(),
        );
        if !pump_verification_messages(Duration::from_secs(30), |message| {
            message.message == WM_HOTKEY && message.wParam == hotkey
        }) {
            return Err(io::Error::other("Expected global hotkey was not received").into());
        }
        report.push(format!(
            "Global hotkey {}: Windows delivered WM_HOTKEY",
            shortcut.display()
        ));
    } else {
        SendMessageW(window, WM_HOTKEY, hotkey, 0);
        report.push(format!(
            "Global hotkey {}: registered and dispatch verified",
            shortcut.display()
        ));
    }
    if snapshot().state != RunState::Running {
        return Err(io::Error::other("Global hotkey did not start the timer").into());
    }
    std::thread::sleep(Duration::from_millis(150));
    SendMessageW(window, WM_POWERBROADCAST, PBT_APMSUSPEND as usize, 0);
    let paused = snapshot();
    if paused.state != RunState::Paused {
        return Err(io::Error::other("Suspend broadcast did not pause the timer").into());
    }
    SendMessageW(
        window,
        WM_POWERBROADCAST,
        PBT_APMRESUMEAUTOMATIC as usize,
        0,
    );
    if snapshot().state != RunState::Paused || snapshot().remaining != paused.remaining {
        return Err(io::Error::other("Resume broadcast changed the paused interval").into());
    }
    report.push("Suspend/resume Win32 broadcasts: timer paused and time preserved".into());

    if !test_notification() {
        return Err(io::Error::other("Windows rejected the notification request").into());
    }
    let shown = pump_verification_messages(Duration::from_secs(4), |message| {
        message.message == TRAY_MESSAGE && message.lParam as u32 == NIN_BALLOONSHOW
    });
    report.push(if shown {
        "Test notification: Windows reported it was displayed".into()
    } else {
        "Test notification: accepted by Windows; visual delivery callback not observed".into()
    });
    for phase in [Phase::Focus, Phase::ShortBreak] {
        if !test_sound(phase) {
            return Err(io::Error::other("Windows rejected a completion sound").into());
        }
        pump_verification_messages(Duration::from_millis(600), |_| false);
    }
    report.push("Both completion sounds: accepted by Windows audio API".into());

    SendMessageW(window, WM_HOTKEY, hotkey, 0);
    if snapshot().state != RunState::Running {
        return Err(io::Error::other("Timer did not resume").into());
    }
    std::thread::sleep(Duration::from_millis(150));
    if SendMessageW(window, WM_QUERYENDSESSION, 0, 0) == 0 || snapshot().state != RunState::Paused {
        return Err(io::Error::other("End-session broadcast did not save the timer").into());
    }
    let expected = snapshot().remaining;
    SendMessageW(window, WM_ENDSESSION, 1, 0);
    APP.with(|app| {
        app.borrow_mut().take();
    });
    let mut reopened = Controller::new(Store::open(database)?)?;
    let restored = reopened.snapshot(Duration::ZERO);
    if restored.state != RunState::Paused
        || restored.remaining != expected
        || reopened.selected_id() != Some(project)
        || reopened.preferences().intervals.focus_minutes != 2
    {
        return Err(io::Error::other(
            "Session recovery did not preserve the timer and preferences",
        )
        .into());
    }
    reopened.reset(Duration::ZERO, wall_now())?;
    let history = reopened.history(10)?;
    if history.len() != 1
        || history[0].session.project_id != Some(project)
        || history[0].session.actual_duration <= 0.0
    {
        return Err(
            io::Error::other("Recovered focus history did not preserve confirmed time").into(),
        );
    }
    report.push(
        "End-session broadcast, database reopen, preferences and focus history: passed".into(),
    );
    Ok(report.join("\n"))
}

unsafe fn pump_verification_messages(timeout: Duration, matches: impl Fn(&MSG) -> bool) -> bool {
    let start = Instant::now();
    let mut message: MSG = zeroed();
    while start.elapsed() < timeout {
        while PeekMessageW(&mut message, null_mut(), 0, 0, PM_REMOVE) != 0 {
            if message.message == WM_QUIT {
                return false;
            }
            let matched = matches(&message);
            TranslateMessage(&message);
            DispatchMessageW(&message);
            if matched {
                return true;
            }
        }
        std::thread::sleep(Duration::from_millis(15));
    }
    false
}

unsafe fn update_icon(window: HWND, operation: u32) -> bool {
    let mut icon: NOTIFYICONDATAW = zeroed();
    icon.cbSize = size_of::<NOTIFYICONDATAW>() as u32;
    icon.hWnd = window;
    icon.uID = 1;
    let mut candidate = None;
    if operation != NIM_DELETE {
        let snapshot = snapshot();
        let state = match snapshot.state {
            RunState::Ready => tr("ready"),
            RunState::Running => tr("running"),
            RunState::Paused => tr("paused"),
        };
        let tooltip = if pending_save() {
            tr("Luma — Retry saving the timer checkpoint").to_owned()
        } else if snapshot.state == RunState::Running {
            format!("Luma — {} ({state})", tr(snapshot.phase.label()))
        } else {
            format!(
                "Luma — {} {} ({state})",
                tr(snapshot.phase.label()),
                snapshot.time_text()
            )
        };
        icon.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
        icon.uCallbackMessage = TRAY_MESSAGE;
        let palette = crate::ui::palette();
        let (background, accent) = if snapshot.state == RunState::Paused {
            (palette.surface, palette.muted)
        } else if snapshot.phase == Phase::Focus {
            (palette.timer_focus[1], palette.focus)
        } else {
            (palette.timer_break[1], palette.rest)
        };
        let old = TRAY_ICON.with(Cell::get);
        if !old.is_some_and(|(bg, fg, _)| bg == background && fg == accent) {
            let created = crate::system::themed_icon(background, accent);
            if !created.is_null() {
                candidate = Some((background, accent, created));
            }
        }
        icon.hIcon = candidate
            .or(old)
            .map_or_else(crate::system::application_icon, |(_, _, icon)| icon);
        for (destination, source) in icon.szTip.iter_mut().take(127).zip(tooltip.encode_utf16()) {
            *destination = source;
        }
    }
    let success = Shell_NotifyIconW(operation, &icon) != 0;
    TRAY_AVAILABLE.with(|available| available.set(operation != NIM_DELETE && success));
    if operation == NIM_DELETE {
        if let Some((_, _, old)) = TRAY_ICON.with(|icon| icon.replace(None)) {
            DestroyIcon(old);
        }
    } else if let Some((bg, fg, created)) = candidate {
        if success {
            if let Some((_, _, old)) = TRAY_ICON.with(|icon| icon.replace(Some((bg, fg, created))))
            {
                DestroyIcon(old);
            }
        } else {
            DestroyIcon(created);
        }
    }
    success
}

unsafe fn schedule_completion(window: HWND) {
    KillTimer(window, COMPLETION_TIMER);
    let snapshot = snapshot();
    if snapshot.state == RunState::Running {
        // A single deadline wake-up is sufficient while the tray menu is closed.
        let milliseconds = snapshot.remaining.as_millis()
            + u128::from(snapshot.remaining.subsec_nanos() % 1_000_000 != 0);
        let delay = milliseconds.clamp(1, u32::MAX as u128) as u32;
        if SetTimer(window, COMPLETION_TIMER, delay, None) == 0 {
            let _ = change(|controller, now, wall| controller.pause(now, wall));
            show_error("Unable to schedule the timer. The interval has been paused.");
        }
    }
}

unsafe fn refresh(window: HWND) {
    schedule_completion(window);
    if !update_icon(window, NIM_MODIFY) {
        update_icon(window, NIM_ADD);
    }
    workspace::refresh();
    crate::window::refresh();
    crate::history::refresh(with_app(|app| app.controller.history_revision()));
    crate::crystal::refresh(analytics_revision());
}

fn finish_if_due() -> bool {
    change(|controller, now, wall| controller.finish_if_due(now, wall)).unwrap_or(true)
}

pub(crate) fn snapshot() -> Snapshot {
    with_app(App::snapshot)
}
pub(crate) fn preferences() -> Preferences {
    with_app(|app| app.controller.preferences().clone())
}
pub(crate) fn can_configure_system() -> bool {
    with_app(|app| !app.benchmark)
}

fn refresh_appearance() {
    workspace::appearance_changed();
    crate::window::appearance_changed();
    crate::crystal::appearance_changed();
    crate::history::appearance_changed();
    crate::projects::appearance_changed();
    crate::settings::post_refresh();
}

pub(crate) fn update_preferences(next: Preferences) -> StorageResult<bool> {
    let old = preferences();
    let result = change(|controller, now, wall| controller.update_preferences(next, now, wall));
    if matches!(result, Ok(true)) {
        let current = preferences();
        if old.theme != current.theme
            || old.appearance != current.appearance
            || old.language != current.language
        {
            if crate::ui::apply(&current) {
                refresh_appearance();
            }
        }
        crate::settings::post_refresh();
    }
    refresh_ui();
    result
}

pub(crate) fn suspend_shortcuts() {
    if can_configure_system() {
        crate::hotkeys::suspend(TRAY_WINDOW.with(Cell::get));
    }
}
pub(crate) fn resume_shortcuts() {
    if can_configure_system() {
        crate::hotkeys::configure(TRAY_WINDOW.with(Cell::get), &preferences().shortcuts);
    }
}
pub(crate) fn assign_shortcut(
    action: ShortcutAction,
    shortcut: Option<Shortcut>,
    recording: bool,
) -> StorageResult<()> {
    if !can_configure_system() {
        return Err(io::Error::other("Unavailable").into());
    }
    let old = preferences();
    if let Some(shortcut) = shortcut {
        if !shortcut.valid() {
            return Err(io::Error::other("Choose a shortcut with Ctrl, Alt or Win.").into());
        }
        if old
            .shortcuts
            .iter()
            .enumerate()
            .any(|(index, current)| index != action.index() && *current == Some(shortcut))
        {
            return Err(io::Error::other("This shortcut is already assigned.").into());
        }
    }
    let mut next = old.clone();
    next.shortcuts[action.index()] = shortcut;
    let window = TRAY_WINDOW.with(Cell::get);
    crate::hotkeys::configure(window, &next.shortcuts);
    if shortcut.is_some() && crate::hotkeys::unavailable(action) {
        if recording {
            crate::hotkeys::suspend(window);
        } else {
            crate::hotkeys::configure(window, &old.shortcuts);
        }
        return Err(io::Error::other("This shortcut is unavailable in Windows.").into());
    }
    if let Err(error) =
        change(|controller, now, wall| controller.update_preferences(next, now, wall))
    {
        if recording {
            crate::hotkeys::suspend(window);
        } else {
            crate::hotkeys::configure(window, &old.shortcuts);
        }
        return Err(error);
    }
    refresh_ui();
    crate::settings::post_refresh();
    Ok(())
}

pub(crate) fn test_notification() -> bool {
    can_configure_system()
        && preferences().notifications.enabled
        && crate::system::notify(
            TRAY_WINDOW.with(Cell::get),
            crate::ui::tr("Luma test"),
            crate::ui::tr("Notifications are working."),
        )
}
pub(crate) fn test_sound(phase: Phase) -> bool {
    can_configure_system() && crate::system::play_sound(phase)
}

pub(crate) fn pending_save() -> bool {
    with_app(|app| app.controller.has_pending_save())
}
pub(crate) fn projects() -> Vec<Project> {
    with_app(|app| app.controller.projects().to_vec())
}
pub(crate) fn selected_project() -> Option<Project> {
    with_app(|app| app.controller.selected_project().cloned())
}
pub(crate) fn can_select_project() -> bool {
    with_app(|app| app.controller.can_select_project())
}
pub(crate) fn can_archive(id: Uuid) -> bool {
    with_app(|app| app.controller.can_archive(id))
}
pub(crate) fn history(limit: usize) -> StorageResult<Vec<HistoryEntry>> {
    with_app(|app| app.controller.history(limit))
}
pub(crate) fn history_revision() -> u64 {
    with_app(|app| app.controller.history_revision())
}
pub(crate) fn analytics_revision() -> u64 {
    with_app(|app| app.controller.analytics_revision())
}
pub(crate) fn analytics_segments(range: Range) -> StorageResult<Vec<AnalyticsSegment>> {
    with_app(|app| app.controller.analytics_segments(range))
}

fn refresh_ui() {
    let window = TRAY_WINDOW.with(Cell::get);
    if !window.is_null() {
        unsafe {
            refresh(window);
        }
    }
}

pub(crate) fn select_project(id: Option<Uuid>) -> StorageResult<bool> {
    let result = change(|controller, now, wall| controller.select_project(id, now, wall));
    refresh_ui();
    result
}
pub(crate) fn save_project(
    id: Option<Uuid>,
    name: &str,
    color: ProjectColor,
) -> StorageResult<bool> {
    let result = change(|controller, now, wall| match id {
        Some(id) => controller.edit_project(id, name, color, now, wall),
        None => controller
            .create_project(name, color, now, wall)
            .map(|_| true),
    });
    refresh_ui();
    result
}
pub(crate) fn archive_project(id: Uuid, archived: bool) -> StorageResult<bool> {
    let result = change(|controller, now, wall| controller.set_archived(id, archived, now, wall));
    refresh_ui();
    result
}

pub(crate) fn perform(action: Action) {
    match action {
        Action::Projects => {
            if finish_if_due() {
                refresh_ui();
            }
            let owner = workspace::handle();
            if !owner.is_null() {
                crate::projects::show_menu(owner);
            }
            return;
        }
        Action::History => {
            if let Err(error) = workspace::show(Page::History) {
                show_error(&error.to_string());
            }
            return;
        }
        Action::Analytics => {
            if finish_if_due() {
                refresh_ui();
            }
            if let Err(error) = workspace::show(Page::Analytics) {
                show_error(&error.to_string());
            }
            return;
        }
        Action::Settings => {
            if let Err(error) = workspace::show(Page::Settings) {
                show_error(&error.to_string());
            }
            return;
        }
        _ => {}
    }
    let result = change(|controller, now, wall| match action {
        Action::Toggle => controller.toggle(now, wall),
        Action::Reset => controller.reset(now, wall),
        Action::Skip => controller.skip(now, wall),
        Action::Select(phase) => controller.select_phase(phase, now, wall),
        Action::Retry => controller.retry_save(),
        Action::Projects | Action::History | Action::Analytics | Action::Settings => unreachable!(),
    });
    refresh_ui();
    if let Err(error) = result {
        if action == Action::Retry || !pending_save() {
            show_error(&error.to_string());
        }
    }
}

fn open_window() {
    if finish_if_due() {
        let window = TRAY_WINDOW.with(Cell::get);
        unsafe {
            refresh(window);
        }
    }
    if let Err(error) = workspace::show(Page::Timer) {
        show_error(&error.to_string());
    }
}

unsafe fn menu_item(menu: HMENU, flags: u32, id: usize, title: &str) {
    AppendMenuW(menu, flags, id, wide(tr(title)).as_ptr());
}

unsafe fn show_menu(window: HWND) {
    if finish_if_due() {
        refresh(window);
    }
    let snapshot = snapshot();
    let menu = CreatePopupMenu();
    if menu.is_null() {
        return;
    }
    menu_item(
        menu,
        MF_STRING | MF_GRAYED,
        0,
        &format!("{}  {}", tr(snapshot.phase.label()), snapshot.time_text()),
    );
    AppendMenuW(menu, MF_SEPARATOR, 0, null());
    menu_item(menu, MF_STRING, OPEN, "Open Luma");
    let name =
        selected_project().map_or_else(|| tr("No project").to_owned(), |project| project.name);
    menu_item(
        menu,
        MF_STRING,
        PROJECTS,
        &format!("{}: {}", tr("Project"), name.replace('&', "&&")),
    );
    menu_item(menu, MF_STRING, HISTORY, "History");
    menu_item(menu, MF_STRING, ANALYTICS, "Analytics");
    menu_item(menu, MF_STRING, SETTINGS, "Settings");
    if pending_save() {
        menu_item(menu, MF_STRING, RETRY, "Retry saving checkpoint");
    }
    AppendMenuW(menu, MF_SEPARATOR, 0, null());
    let toggle = match snapshot.state {
        RunState::Ready => "Start",
        RunState::Running => "Pause",
        RunState::Paused => "Resume",
    };
    let timer_flags = if pending_save() { MF_GRAYED } else { MF_STRING };
    menu_item(menu, timer_flags, TOGGLE, toggle);
    menu_item(menu, timer_flags, RESET, "Reset");
    menu_item(menu, timer_flags, SKIP, "Skip");
    AppendMenuW(menu, MF_SEPARATOR, 0, null());
    let phase_flags = if snapshot.state == RunState::Ready && !pending_save() {
        MF_STRING
    } else {
        MF_GRAYED
    };
    for (phase, id) in [
        (Phase::Focus, FOCUS),
        (Phase::ShortBreak, SHORT_BREAK),
        (Phase::LongBreak, LONG_BREAK),
    ] {
        let checked = if phase == snapshot.phase {
            MF_CHECKED
        } else {
            0
        };
        menu_item(menu, phase_flags | checked, id, tr(phase.label()));
    }
    AppendMenuW(menu, MF_SEPARATOR, 0, null());
    menu_item(menu, MF_STRING, EXIT, "Quit Luma");

    let mut cursor: POINT = zeroed();
    if GetCursorPos(&mut cursor) == 0 {
        DestroyMenu(menu);
        return;
    }
    SetForegroundWindow(window);
    let command = TrackPopupMenu(
        menu,
        TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
        cursor.x,
        cursor.y,
        0,
        window,
        null(),
    ) as usize;
    DestroyMenu(menu);
    PostMessageW(window, WM_NULL, 0, 0);
    if command == EXIT {
        if prepare_to_quit() {
            DestroyWindow(window);
        }
        return;
    }
    if command == OPEN {
        open_window();
        return;
    }
    if command == PROJECTS {
        crate::projects::show_menu(window);
        return;
    }
    if command == HISTORY {
        perform(Action::History);
        return;
    }
    if command == ANALYTICS {
        perform(Action::Analytics);
        return;
    }
    if command == SETTINGS {
        perform(Action::Settings);
        return;
    }
    if command == RETRY {
        perform(Action::Retry);
        return;
    }
    if command == 0 {
        return;
    }
    if finish_if_due() {
        refresh(window);
        return;
    }
    let current = self::snapshot();
    if current.phase != snapshot.phase || current.state != snapshot.state {
        return;
    }
    let action = match command {
        TOGGLE => Action::Toggle,
        RESET => Action::Reset,
        SKIP => Action::Skip,
        FOCUS => Action::Select(Phase::Focus),
        SHORT_BREAK => Action::Select(Phase::ShortBreak),
        LONG_BREAK => Action::Select(Phase::LongBreak),
        _ => return,
    };
    perform(action);
}

pub(crate) fn has_tray_icon() -> bool {
    TRAY_AVAILABLE.with(Cell::get)
}

pub(crate) fn request_quit() {
    let window = TRAY_WINDOW.with(Cell::get);
    if !window.is_null() {
        unsafe {
            PostMessageW(window, WM_CLOSE, 0, 0);
        }
    }
}

fn prepare_to_quit() -> bool {
    let result = change(|controller, now, wall| controller.prepare_to_quit(now, wall));
    refresh_ui();
    match result {
        Ok(()) => true,
        Err(error) => {
            show_error(&error.to_string());
            false
        }
    }
}

unsafe extern "system" fn window_proc(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    if TASKBAR_CREATED.with(|registered| registered.get() != 0 && registered.get() == message) {
        update_icon(window, NIM_ADD);
        return 0;
    }
    match message {
        WM_HOTKEY => {
            if let Some(action) = crate::hotkeys::action(wparam) {
                match action {
                    ShortcutAction::Toggle => perform(Action::Toggle),
                    ShortcutAction::Reset => perform(Action::Reset),
                    ShortcutAction::Skip => perform(Action::Skip),
                    ShortcutAction::Timer => open_window(),
                    ShortcutAction::Analytics => perform(Action::Analytics),
                    ShortcutAction::Settings => perform(Action::Settings),
                }
            }
            0
        }
        WM_SETTINGCHANGE | WM_THEMECHANGED => {
            if crate::ui::apply(&preferences()) {
                refresh_appearance();
                refresh(window);
            }
            0
        }
        OPEN_MESSAGE => {
            open_window();
            0
        }
        TRAY_MESSAGE if lparam as u32 == WM_LBUTTONUP => {
            open_window();
            0
        }
        TRAY_MESSAGE if lparam as u32 == WM_RBUTTONUP => {
            show_menu(window);
            0
        }
        WM_TIMER if wparam == COMPLETION_TIMER => {
            finish_if_due();
            refresh(window);
            0
        }
        WM_POWERBROADCAST if wparam == PBT_APMSUSPEND as usize => {
            let _ = change(|controller, now, wall| controller.pause(now, wall));
            refresh(window);
            1
        }
        WM_QUERYENDSESSION => {
            let result = change(|controller, now, wall| controller.prepare_to_quit(now, wall));
            refresh(window);
            i32::from(result.is_ok()) as isize
        }
        WM_ENDSESSION if wparam != 0 => {
            DestroyWindow(window);
            0
        }
        WM_CLOSE => {
            if prepare_to_quit() {
                DestroyWindow(window);
            }
            0
        }
        WM_DESTROY => {
            workspace::close();
            crate::hotkeys::suspend(window);
            KillTimer(window, COMPLETION_TIMER);
            update_icon(window, NIM_DELETE);
            TRAY_WINDOW.with(|handle| handle.set(null_mut()));
            PostQuitMessage(0);
            0
        }
        _ => DefWindowProcW(window, message, wparam, lparam),
    }
}

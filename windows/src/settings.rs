use crate::{
    system::Autostart,
    tray::{self, wide},
    ui::{self, colorref, tr},
};
use luma_windows::preferences::{
    Appearance, Intervals, Language, Preferences, Shortcut, ShortcutAction, Theme, MOD_ALT,
    MOD_CTRL, MOD_SHIFT, MOD_WIN,
};
use luma_windows::timer::Phase;
use std::cell::{Cell, RefCell};
use std::io;
use std::mem::zeroed;
use std::ptr::{null, null_mut};
use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, RECT, WPARAM};
use windows_sys::Win32::Graphics::Gdi::*;
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::System::SystemServices::SS_NOPREFIX;
use windows_sys::Win32::UI::Controls::{
    DRAWITEMSTRUCT, ODS_DISABLED, ODS_FOCUS, ODS_SELECTED, ODT_BUTTON,
};
use windows_sys::Win32::UI::HiDpi::GetDpiForWindow;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    EnableWindow, GetFocus, GetKeyState, SetFocus, VK_CONTROL, VK_ESCAPE, VK_LWIN, VK_MENU,
    VK_RETURN, VK_RWIN, VK_SHIFT,
};
use windows_sys::Win32::UI::WindowsAndMessaging::*;

const REFRESH: u32 = WM_APP + 20;
const TAB: usize = 10;
const THEME: usize = 100;
const APPEARANCE: usize = 110;
const LANGUAGE: usize = 120;
const STARTUP: usize = 130;
const INTERVAL: usize = 200;
const APPLY: usize = 204;
const DEFAULTS: usize = 205;
const STEP: usize = 210;
const NOTIFY: usize = 300;
const NOTIFY_FOCUS: usize = 301;
const NOTIFY_BREAK: usize = 302;
const TEST_NOTIFY: usize = 303;
const SOUND: usize = 304;
const TEST_FOCUS: usize = 305;
const TEST_BREAK: usize = 306;
const RECORD: usize = 400;
const CLEAR: usize = 420;
const NOTICE: usize = 900;
const LABEL: usize = 1000;
const SECTION: usize = 2000;

struct Settings {
    window: HWND,
    tab: usize,
    children: Vec<HWND>,
    font: HFONT,
    layout_dpi: i32,
    background: HBRUSH,
    surface: HBRUSH,
    recording: Option<ShortcutAction>,
    notice: String,
    startup: Option<Autostart>,
}

thread_local! {
    static SETTINGS: RefCell<Option<Settings>> = const { RefCell::new(None) };
    static REGISTERED: Cell<bool> = const { Cell::new(false) };
    static REFRESH_PENDING: Cell<bool> = const { Cell::new(false) };
}

pub fn create(parent: HWND, bounds: RECT) -> io::Result<HWND> {
    unsafe {
        let instance = GetModuleHandleW(null());
        let class_name = wide("LumaSettingsWindow");
        if !REGISTERED.with(Cell::get) {
            let class = WNDCLASSW {
                lpfnWndProc: Some(window_proc),
                hInstance: instance,
                hCursor: LoadCursorW(null_mut(), IDC_ARROW),
                hIcon: crate::system::application_icon(),
                lpszClassName: class_name.as_ptr(),
                ..zeroed()
            };
            if RegisterClassW(&class) == 0 {
                return Err(io::Error::last_os_error());
            }
            REGISTERED.with(|registered| registered.set(true));
        }
        let window = CreateWindowExW(
            WS_EX_CONTROLPARENT,
            class_name.as_ptr(),
            wide("Luma — Settings").as_ptr(),
            WS_CHILD | WS_CLIPCHILDREN | WS_CLIPSIBLINGS,
            bounds.left,
            bounds.top,
            bounds.right - bounds.left,
            bounds.bottom - bounds.top,
            parent,
            null_mut(),
            instance,
            null(),
        );
        if window.is_null() {
            return Err(io::Error::last_os_error());
        }
        SETTINGS.with(|state| {
            *state.borrow_mut() = Some(Settings {
                window,
                tab: 0,
                children: Vec::new(),
                font: null_mut(),
                layout_dpi: 0,
                background: null_mut(),
                surface: null_mut(),
                recording: None,
                notice: String::new(),
                startup: None,
            })
        });
        if let Err(error) = rebuild() {
            DestroyWindow(window);
            return Err(error);
        }
        Ok(window)
    }
}

pub fn post_refresh() {
    let window = SETTINGS.with(|state| state.borrow().as_ref().map(|state| state.window));
    if let Some(window) = window {
        if REFRESH_PENDING.with(|pending| pending.replace(true)) {
            return;
        }
        unsafe {
            if PostMessageW(window, REFRESH, 0, 0) == 0 {
                REFRESH_PENDING.with(|pending| pending.set(false));
            }
        }
    }
}

fn notice(text: &str) {
    let window = SETTINGS.with(|state| {
        let mut state = state.borrow_mut();
        let state = state.as_mut()?;
        state.notice = tr(text).to_owned();
        Some(state.window)
    });
    if let Some(window) = window {
        unsafe {
            SetWindowTextW(GetDlgItem(window, NOTICE as i32), wide(tr(text)).as_ptr());
        }
    }
}

pub(crate) fn recording_active() -> bool {
    SETTINGS.with(|state| {
        state
            .borrow()
            .as_ref()
            .is_some_and(|state| state.recording.is_some())
    })
}

pub(crate) fn activated() {
    let startup = SETTINGS.with(|state| {
        state
            .borrow()
            .as_ref()
            .filter(|state| state.tab == 0)
            .map(|state| state.startup)
    });
    if let Some(previous) = startup {
        if tray::can_configure_system() && crate::system::autostart_status().ok() != previous {
            post_refresh();
        }
    }
}

pub(crate) fn cancel_recording() {
    let active = SETTINGS.with(|state| {
        state
            .borrow_mut()
            .as_mut()
            .and_then(|state| state.recording.take())
            .is_some()
    });
    if active {
        tray::resume_shortcuts();
        post_refresh();
    }
}

fn scale(window: HWND) -> i32 {
    let panel = SETTINGS.with(|state| state.borrow().as_ref().map_or(window, |state| state.window));
    unsafe {
        let dpi = GetDpiForWindow(panel).max(96) as i32;
        let mut bounds: RECT = zeroed();
        GetClientRect(panel, &mut bounds);
        if bounds.right > 0 && bounds.bottom > 0 {
            dpi.min(bounds.right * 96 / 680)
                .min(bounds.bottom * 96 / 460)
                .max(1)
        } else {
            dpi
        }
    }
}

unsafe fn child(
    parent: HWND,
    class: &str,
    title: &str,
    style: u32,
    exstyle: u32,
    id: usize,
    bounds: [i32; 4],
) -> io::Result<HWND> {
    let dpi = scale(parent);
    let [x, y, w, h] = bounds.map(|value| value * dpi / 96);
    let control = CreateWindowExW(
        exstyle,
        wide(class).as_ptr(),
        wide(title).as_ptr(),
        WS_CHILD | style,
        x,
        y,
        w,
        h,
        parent,
        id as HMENU,
        GetModuleHandleW(null()),
        null(),
    );
    if control.is_null() {
        return Err(io::Error::last_os_error());
    }
    let font = SETTINGS.with(|state| {
        let mut state = state.borrow_mut();
        let state = state.as_mut().expect("settings open");
        state.children.push(control);
        state.font
    });
    SendMessageW(control, WM_SETFONT, font as WPARAM, 0);
    if class == "BUTTON" {
        ui::prepare_button(control);
    }
    Ok(control)
}

unsafe fn label(window: HWND, text: &str, bounds: [i32; 4], section: bool) -> io::Result<()> {
    child(
        window,
        "STATIC",
        tr(text),
        SS_NOPREFIX as u32,
        0,
        if section { SECTION } else { LABEL },
        bounds,
    )?;
    Ok(())
}
unsafe fn button(
    window: HWND,
    text: &str,
    id: usize,
    bounds: [i32; 4],
    enabled: bool,
) -> io::Result<()> {
    let control = child(
        window,
        "BUTTON",
        tr(text),
        WS_TABSTOP | BS_OWNERDRAW as u32,
        0,
        id,
        bounds,
    )?;
    EnableWindow(control, i32::from(enabled));
    Ok(())
}
unsafe fn toggle(
    window: HWND,
    text: &str,
    id: usize,
    y: i32,
    value: bool,
    enabled: bool,
) -> io::Result<()> {
    label(window, text, [36, y + 5, 490, 24], false)?;
    button(
        window,
        if value { "Enabled" } else { "Disabled" },
        id,
        [530, y, 112, 32],
        enabled,
    )
}
unsafe fn numbers(
    window: HWND,
    title: &str,
    id: usize,
    y: i32,
    value: u32,
    unit: bool,
) -> io::Result<()> {
    label(window, title, [36, y + 5, 420, 23], false)?;
    let edit = child(
        window,
        "EDIT",
        &value.to_string(),
        WS_TABSTOP | ES_NUMBER as u32 | ES_CENTER as u32 | ES_AUTOHSCROLL as u32,
        0,
        id,
        [500, y + 6, 43, 22],
    )?;
    SendMessageW(
        edit,
        windows_sys::Win32::UI::Controls::EM_SETLIMITTEXT,
        3,
        0,
    );
    let step = STEP + (id - INTERVAL) * 2;
    button(window, "−", step, [464, y, 32, 34], true)?;
    button(window, "+", step + 1, [547, y, 32, 34], true)?;
    if unit {
        label(window, "Minutes", [590, y + 7, 65, 23], false)?;
    }
    Ok(())
}

unsafe fn general(window: HWND, startup: Option<Autostart>) -> io::Result<()> {
    label(window, "Appearance", [22, 60, 280, 23], true)?;
    label(window, "Theme", [36, 102, 150, 26], false)?;
    for (index, theme) in Theme::ALL.into_iter().enumerate() {
        button(
            window,
            theme.label(),
            THEME + index,
            [205 + 148 * index as i32, 92, 139, 42],
            true,
        )?;
    }
    label(window, "Appearance mode", [36, 158, 220, 24], false)?;
    for (index, appearance) in Appearance::ALL.into_iter().enumerate() {
        button(
            window,
            appearance.label(),
            APPEARANCE + index,
            [317 + 111 * index as i32, 151, 105, 34],
            true,
        )?;
    }
    label(window, "Language", [36, 211, 220, 24], false)?;
    for (index, language) in Language::ALL.into_iter().enumerate() {
        button(
            window,
            language.label(),
            LANGUAGE + index,
            [317 + 111 * index as i32, 204, 105, 34],
            true,
        )?;
    }
    label(window, "Startup", [22, 260, 280, 23], true)?;
    toggle(
        window,
        "Launch at login",
        STARTUP,
        301,
        startup.is_some_and(Autostart::enabled),
        startup.is_some() && tray::can_configure_system(),
    )?;
    label(window, "Status", [36, 348, 280, 25], false)?;
    label(
        window,
        startup.map_or("Unavailable", Autostart::label),
        [455, 348, 188, 25],
        false,
    )?;
    label(
        window,
        "Luma opens in the notification area at login.",
        [36, 389, 610, 24],
        false,
    )?;
    Ok(())
}
unsafe fn timer(window: HWND, prefs: &Preferences) -> io::Result<()> {
    label(window, "Intervals", [22, 60, 280, 23], true)?;
    numbers(
        window,
        "Focus",
        INTERVAL,
        96,
        prefs.intervals.focus_minutes,
        true,
    )?;
    numbers(
        window,
        "Short break",
        INTERVAL + 1,
        144,
        prefs.intervals.short_break_minutes,
        true,
    )?;
    numbers(
        window,
        "Long break",
        INTERVAL + 2,
        192,
        prefs.intervals.long_break_minutes,
        true,
    )?;
    label(window, "Cycle", [22, 242, 280, 23], true)?;
    numbers(
        window,
        "Focus sessions before long break",
        INTERVAL + 3,
        279,
        prefs.intervals.sessions_per_cycle,
        false,
    )?;
    label(
        window,
        "Changes apply to the next ready interval. The current session keeps its duration.",
        [36, 326, 610, 46],
        false,
    )?;
    button(
        window,
        "Restore defaults",
        DEFAULTS,
        [36, 382, 174, 34],
        true,
    )?;
    button(window, "Apply intervals", APPLY, [470, 382, 172, 34], true)
}
unsafe fn notifications(window: HWND, prefs: &Preferences) -> io::Result<()> {
    label(window, "Notifications", [22, 60, 280, 23], true)?;
    toggle(
        window,
        "Show completion notifications",
        NOTIFY,
        95,
        prefs.notifications.enabled,
        true,
    )?;
    toggle(
        window,
        "Focus completed",
        NOTIFY_FOCUS,
        139,
        prefs.notifications.focus_finished,
        prefs.notifications.enabled,
    )?;
    toggle(
        window,
        "Break completed",
        NOTIFY_BREAK,
        183,
        prefs.notifications.break_finished,
        prefs.notifications.enabled,
    )?;
    label(
        window,
        "Windows notification settings apply.",
        [36, 226, 390, 25],
        false,
    )?;
    button(
        window,
        "Send test notification",
        TEST_NOTIFY,
        [438, 222, 204, 34],
        prefs.notifications.enabled && tray::can_configure_system(),
    )?;
    label(window, "Completion sounds", [22, 276, 280, 23], true)?;
    toggle(
        window,
        "Play completion sound",
        SOUND,
        309,
        prefs.notifications.sound,
        true,
    )?;
    label(
        window,
        "Sound is independent of notification banners.",
        [36, 349, 610, 25],
        false,
    )?;
    button(
        window,
        "Test focus sound",
        TEST_FOCUS,
        [36, 382, 192, 34],
        tray::can_configure_system(),
    )?;
    button(
        window,
        "Test break sound",
        TEST_BREAK,
        [239, 382, 192, 34],
        tray::can_configure_system(),
    )
}
unsafe fn shortcuts(
    window: HWND,
    prefs: &Preferences,
    recording: Option<ShortcutAction>,
) -> io::Result<()> {
    label(window, "Shortcuts", [22, 60, 300, 23], true)?;
    for action in ShortcutAction::ALL {
        let index = action.index();
        let y = 96 + 47 * index as i32;
        label(window, action.label(), [36, y + 5, 292, 24], false)?;
        let text = if recording == Some(action) {
            tr("Press shortcut…").to_owned()
        } else {
            let mut text = prefs.shortcuts[index].map_or_else(
                || tr("Not assigned").to_owned(),
                |shortcut| shortcut.display(),
            );
            if crate::hotkeys::unavailable(action) {
                text.push_str("  ⚠");
            }
            text
        };
        button(
            window,
            &text,
            RECORD + index,
            [320, y, 220, 34],
            tray::can_configure_system(),
        )?;
        button(
            window,
            "Clear",
            CLEAR + index,
            [552, y, 90, 34],
            prefs.shortcuts[index].is_some() && tray::can_configure_system(),
        )?;
    }
    label(
        window,
        "Use Ctrl, Alt or Win with a key; Esc cancels recording.",
        [36, 391, 610, 28],
        false,
    )?;
    Ok(())
}

unsafe fn rebuild() -> io::Result<()> {
    let state = SETTINGS.with(|state| {
        let mut state = state.borrow_mut();
        let state = state.as_mut()?;
        Some((
            state.window,
            state.tab,
            state.recording,
            state.notice.clone(),
            std::mem::take(&mut state.children),
            state.font,
            state.background,
            state.surface,
        ))
    });
    let Some((window, tab, recording, text, children, old_font, old_background, old_surface)) =
        state
    else {
        return Ok(());
    };
    let redraw = ui::RedrawGuard::new(window);
    for child in children {
        DestroyWindow(child);
    }
    let palette = ui::palette();
    let dpi = scale(window);
    let font = CreateFontW(
        -14 * dpi / 96,
        0,
        0,
        0,
        400,
        0,
        0,
        0,
        DEFAULT_CHARSET as u32,
        OUT_DEFAULT_PRECIS as u32,
        CLIP_DEFAULT_PRECIS as u32,
        CLEARTYPE_QUALITY as u32,
        DEFAULT_PITCH as u32,
        wide("Segoe UI").as_ptr(),
    );
    let background = CreateSolidBrush(colorref(palette.background));
    let surface = CreateSolidBrush(colorref(palette.surface));
    SETTINGS.with(|state| {
        let mut state = state.borrow_mut();
        let state = state.as_mut().expect("settings open");
        state.font = font;
        state.layout_dpi = dpi;
        state.background = background;
        state.surface = surface;
        state.startup = if tab == 0 && tray::can_configure_system() {
            crate::system::autostart_status().ok()
        } else {
            None
        };
    });
    for object in [old_font, old_background, old_surface] {
        if !object.is_null() {
            DeleteObject(object);
        }
    }
    for (index, title) in ["General", "Timer", "Notifications", "Shortcuts"]
        .into_iter()
        .enumerate()
    {
        button(
            window,
            title,
            TAB + index,
            [22 + 160 * index as i32, 16, 156, 32],
            true,
        )?;
    }
    let prefs = tray::preferences();
    match tab {
        0 => general(
            window,
            SETTINGS.with(|state| state.borrow().as_ref().and_then(|state| state.startup)),
        )?,
        1 => timer(window, &prefs)?,
        2 => notifications(window, &prefs)?,
        _ => shortcuts(window, &prefs, recording)?,
    }
    child(
        window,
        "STATIC",
        &text,
        SS_NOPREFIX as u32,
        0,
        NOTICE,
        [22, 430, 636, 25],
    )?;
    let children = SETTINGS.with(|state| {
        state
            .borrow()
            .as_ref()
            .map(|state| state.children.clone())
            .unwrap_or_default()
    });
    for control in children {
        ShowWindow(control, SW_SHOWNA);
    }
    InvalidateRect(window, null(), 0);
    drop(redraw);
    if recording.is_some() {
        SetFocus(window);
    }
    Ok(())
}

fn update(mut prefs: Preferences, change: impl FnOnce(&mut Preferences)) {
    change(&mut prefs);
    if let Err(error) = tray::update_preferences(prefs) {
        notice(&error.to_string());
    } else {
        notice("");
        post_refresh();
    }
}

unsafe fn number(window: HWND, id: usize) -> Option<u32> {
    let control = GetDlgItem(window, id as i32);
    let mut buffer = [0u16; 16];
    let length = GetWindowTextW(control, buffer.as_mut_ptr(), buffer.len() as i32);
    if length <= 0 {
        return None;
    }
    String::from_utf16_lossy(&buffer[..length as usize])
        .parse()
        .ok()
}

pub(crate) fn verify_interval_controls(window: HWND) -> io::Result<()> {
    unsafe {
        let pending = REFRESH_PENDING.with(Cell::get);
        activated();
        if REFRESH_PENDING.with(Cell::get) != pending {
            return Err(io::Error::other(
                "Unchanged settings requested a rebuild on activation",
            ));
        }
        for tab in [0, 2, 3, 1] {
            command(window, TAB + tab);
            rebuild()?;
            let controls = SETTINGS.with(|state| {
                state
                    .borrow()
                    .as_ref()
                    .map(|state| state.children.clone())
                    .unwrap_or_default()
            });
            if controls.is_empty()
                || controls
                    .iter()
                    .any(|control| IsWindowVisible(*control) == 0)
            {
                return Err(io::Error::other(
                    "A settings tab rebuilt with hidden controls",
                ));
            }
            let mut panel: RECT = zeroed();
            GetWindowRect(window, &mut panel);
            for control in controls {
                let mut bounds: RECT = zeroed();
                if GetWindowRect(control, &mut bounds) == 0
                    || bounds.left < panel.left
                    || bounds.top < panel.top
                    || bounds.right > panel.right
                    || bounds.bottom > panel.bottom
                {
                    return Err(io::Error::other(
                        "Settings controls exceed the available panel at its current DPI",
                    ));
                }
            }
            RedrawWindow(
                window,
                null(),
                null_mut(),
                RDW_INVALIDATE | RDW_ALLCHILDREN | RDW_UPDATENOW,
            );
        }
        for (index, maximum) in [180, 180, 180, 20].into_iter().enumerate() {
            let field = INTERVAL + index;
            let edit = GetDlgItem(window, field as i32);
            if edit.is_null()
                || GetWindowLongPtrW(edit, GWL_EXSTYLE) & WS_EX_CLIENTEDGE as isize != 0
            {
                return Err(io::Error::other("Interval field was not created correctly"));
            }
            for (value, step, expected) in [
                (1, 0, 1),
                (1, 1, 2),
                (maximum, 1, maximum),
                (maximum, 0, maximum - 1),
            ] {
                SetWindowTextW(edit, wide(&value.to_string()).as_ptr());
                SendMessageW(window, WM_COMMAND, STEP + index * 2 + step, 0);
                if number(window, field) != Some(expected) {
                    return Err(io::Error::other(
                        "Interval stepper did not respect its bounds",
                    ));
                }
            }
        }
        rebuild()?;
        Ok(())
    }
}

unsafe fn command(window: HWND, id: usize) {
    let prefs = tray::preferences();
    match id {
        TAB..=13 => {
            cancel_recording();
            SETTINGS.with(|state| {
                if let Some(state) = state.borrow_mut().as_mut() {
                    state.tab = id - TAB;
                    state.notice.clear();
                }
            });
            post_refresh();
        }
        THEME..=102 => update(prefs, |p| p.theme = Theme::ALL[id - THEME]),
        APPEARANCE..=112 => update(prefs, |p| p.appearance = Appearance::ALL[id - APPEARANCE]),
        LANGUAGE..=122 => update(prefs, |p| p.language = Language::ALL[id - LANGUAGE]),
        STARTUP => {
            if !tray::can_configure_system() {
                return;
            }
            match crate::system::autostart_status()
                .and_then(|status| crate::system::set_autostart(!status.enabled()))
            {
                Ok(()) => {
                    notice("");
                    post_refresh();
                }
                Err(error) => notice(&error.to_string()),
            }
        }
        APPLY => {
            let values = [0, 1, 2, 3].map(|index| number(window, INTERVAL + index));
            let [Some(focus), Some(short), Some(long), Some(cycle)] = values else {
                notice("Enter 1–180 minutes and 1–20 sessions.");
                return;
            };
            if [focus, short, long]
                .iter()
                .any(|value| !(1..=180).contains(value))
                || !(1..=20).contains(&cycle)
            {
                notice("Enter 1–180 minutes and 1–20 sessions.");
                return;
            }
            update(prefs, |p| {
                p.intervals = Intervals {
                    focus_minutes: focus,
                    short_break_minutes: short,
                    long_break_minutes: long,
                    sessions_per_cycle: cycle,
                }
            });
        }
        DEFAULTS => update(prefs, |p| p.intervals = Intervals::default()),
        STEP..=217 => {
            let index = (id - STEP) / 2;
            let field = INTERVAL + index;
            let maximum = if index == 3 { 20 } else { 180 };
            let current = number(window, field).unwrap_or(1).clamp(1, maximum);
            let next = if id % 2 == 0 {
                current.saturating_sub(1).max(1)
            } else {
                (current + 1).min(maximum)
            };
            SetWindowTextW(
                GetDlgItem(window, field as i32),
                wide(&next.to_string()).as_ptr(),
            );
        }
        NOTIFY => update(prefs, |p| {
            p.notifications.enabled = !p.notifications.enabled
        }),
        NOTIFY_FOCUS => update(prefs, |p| {
            p.notifications.focus_finished = !p.notifications.focus_finished
        }),
        NOTIFY_BREAK => update(prefs, |p| {
            p.notifications.break_finished = !p.notifications.break_finished
        }),
        SOUND => update(prefs, |p| p.notifications.sound = !p.notifications.sound),
        TEST_NOTIFY => notice(if tray::test_notification() {
            "Test notification sent."
        } else {
            "Could not send notification."
        }),
        TEST_FOCUS | TEST_BREAK => {
            if !tray::test_sound(if id == TEST_FOCUS {
                Phase::Focus
            } else {
                Phase::ShortBreak
            }) {
                notice("Could not play system sound.");
            } else {
                notice("");
            }
        }
        RECORD..=405 => {
            if !tray::can_configure_system() {
                return;
            }
            tray::suspend_shortcuts();
            SETTINGS.with(|state| {
                if let Some(state) = state.borrow_mut().as_mut() {
                    state.recording = Some(ShortcutAction::ALL[id - RECORD]);
                    state.notice.clear();
                }
            });
            post_refresh();
        }
        CLEAR..=425 => {
            cancel_recording();
            match tray::assign_shortcut(ShortcutAction::ALL[id - CLEAR], None, false) {
                Ok(()) => {
                    notice("");
                    post_refresh();
                }
                Err(error) => notice(&error.to_string()),
            }
        }
        _ => {}
    }
}

pub fn handle_message(message: &mut MSG) -> bool {
    let state = SETTINGS.with(|state| {
        state
            .borrow()
            .as_ref()
            .map(|state| (state.window, state.recording, state.tab))
    });
    let Some((window, recording, tab)) = state else {
        return false;
    };
    unsafe {
        if message.hwnd != window && IsChild(window, message.hwnd) == 0 {
            return false;
        }
        if let Some(action) = recording {
            if matches!(message.message, WM_KEYDOWN | WM_SYSKEYDOWN) {
                let key = message.wParam as u32;
                if key == VK_ESCAPE as u32 {
                    cancel_recording();
                    return true;
                }
                if matches!(key,0x10..=0x12|0x5b..=0x5c|0xa0..=0xa5) {
                    return true;
                }
                if message.lParam & (1 << 30) != 0 {
                    return true;
                }
                let modifiers = [
                    (VK_CONTROL, MOD_CTRL),
                    (VK_MENU, MOD_ALT),
                    (VK_SHIFT, MOD_SHIFT),
                    (VK_LWIN, MOD_WIN),
                    (VK_RWIN, MOD_WIN),
                ]
                .into_iter()
                .filter(|(key, _)| GetKeyState(*key as i32) < 0)
                .fold(0, |bits, (_, mask)| bits | mask);
                let shortcut = Shortcut { key, modifiers };
                if !shortcut.valid() {
                    notice("Choose a shortcut with Ctrl, Alt or Win.");
                    return true;
                }
                match tray::assign_shortcut(action, Some(shortcut), true) {
                    Ok(()) => {
                        SETTINGS.with(|state| {
                            if let Some(state) = state.borrow_mut().as_mut() {
                                state.recording = None;
                            }
                        });
                        notice("");
                        post_refresh();
                    }
                    Err(error) => notice(&error.to_string()),
                }
                return true;
            }
            if matches!(message.message, WM_SYSKEYUP | WM_SYSCHAR) {
                return true;
            }
        }
        if tab == 1 && message.message == WM_KEYDOWN && message.wParam as u16 == VK_RETURN {
            let focus = GetDlgCtrlID(GetFocus()) as usize;
            if (INTERVAL..=INTERVAL + 3).contains(&focus) {
                command(window, APPLY);
                return true;
            }
        }
        IsDialogMessageW(window, message) != 0
    }
}

fn mix(a: u32, b: u32, percent: u32) -> u32 {
    let channel = |shift: u32| {
        (((a >> shift) & 255) * (100 - percent) + ((b >> shift) & 255) * percent) / 100
    };
    channel(16) << 16 | channel(8) << 8 | channel(0)
}
unsafe fn rounded_box(dc: HDC, bounds: RECT, fill: u32, border: u32, radius: i32) {
    ui::rounded_box(dc, bounds, fill, border, radius);
}
unsafe fn paint(window: HWND) {
    let mut paint: PAINTSTRUCT = zeroed();
    let dc = BeginPaint(window, &mut paint);
    let palette = ui::palette();
    let state = SETTINGS.with(|state| {
        state
            .borrow()
            .as_ref()
            .map(|state| (state.tab, state.background))
    });
    if let Some((tab, background)) = state {
        let mut bounds: RECT = zeroed();
        GetClientRect(window, &mut bounds);
        if !background.is_null() {
            FillRect(dc, &bounds, background);
        }
        let dpi = scale(window);
        let cards: &[[i32; 4]] = match tab {
            0 => &[[20, 84, 660, 248], [20, 288, 660, 421]],
            1 => &[[20, 84, 660, 232], [20, 270, 660, 421]],
            2 => &[[20, 84, 660, 265], [20, 298, 660, 421]],
            _ => &[[20, 84, 660, 421]],
        };
        for card in cards {
            let [left, top, right, bottom] = card.map(|value| value * dpi / 96);
            rounded_box(
                dc,
                RECT {
                    left,
                    top,
                    right,
                    bottom,
                },
                palette.surface,
                palette.border,
                16 * dpi / 96,
            );
        }
        if tab == 1 {
            for y in [96, 144, 192, 279] {
                let [left, top, right, bottom] =
                    [498, y + 2, 545, y + 32].map(|value| value * dpi / 96);
                rounded_box(
                    dc,
                    RECT {
                        left,
                        top,
                        right,
                        bottom,
                    },
                    palette.background,
                    palette.border,
                    10 * dpi / 96,
                );
            }
        }
    }
    EndPaint(window, &paint);
}
unsafe fn draw_button(draw: &DRAWITEMSTRUCT) -> bool {
    if draw.CtlType != ODT_BUTTON {
        return false;
    }
    let palette = ui::palette();
    let prefs = tray::preferences();
    let id = draw.CtlID as usize;
    let tab = SETTINGS.with(|state| state.borrow().as_ref().map_or(0, |state| state.tab));
    let startup = SETTINGS.with(|state| state.borrow().as_ref().and_then(|state| state.startup));
    let selected = match id {
        TAB..=13 => tab == id - TAB,
        THEME..=102 => prefs.theme == Theme::ALL[id - THEME],
        APPEARANCE..=112 => prefs.appearance == Appearance::ALL[id - APPEARANCE],
        LANGUAGE..=122 => prefs.language == Language::ALL[id - LANGUAGE],
        STARTUP => startup.is_some_and(Autostart::enabled),
        NOTIFY => prefs.notifications.enabled,
        NOTIFY_FOCUS => prefs.notifications.focus_finished,
        NOTIFY_BREAK => prefs.notifications.break_finished,
        SOUND => prefs.notifications.sound,
        _ => false,
    };
    let accent = if (THEME..=102).contains(&id) {
        Theme::ALL[id - THEME].palette(palette.dark).focus
    } else {
        palette.focus
    };
    let disabled = draw.itemState & ODS_DISABLED != 0;
    let pressed = draw.itemState & ODS_SELECTED != 0;
    let fill = if selected {
        mix(palette.surface, accent, 20)
    } else if pressed {
        mix(palette.surface, palette.ink, 15)
    } else {
        palette.sidebar
    };
    let border = if draw.itemState & ODS_FOCUS != 0 {
        palette.ink
    } else if selected {
        accent
    } else {
        palette.border
    };
    let resources = SETTINGS.with(|state| {
        state
            .borrow()
            .as_ref()
            .map(|state| (state.font, state.surface, state.background))
    });
    let old_font = if let Some((font, surface, background)) = resources {
        FillRect(
            draw.hDC,
            &draw.rcItem,
            if (TAB..=13).contains(&id) {
                background
            } else {
                surface
            },
        );
        SelectObject(draw.hDC, font)
    } else {
        null_mut()
    };
    rounded_box(
        draw.hDC,
        draw.rcItem,
        fill,
        border,
        10 * scale(draw.hwndItem) / 96,
    );
    let length = GetWindowTextLengthW(draw.hwndItem).max(0) as usize;
    let mut text = vec![0u16; length + 1];
    let count = GetWindowTextW(draw.hwndItem, text.as_mut_ptr(), text.len() as i32);
    let mut bounds = draw.rcItem;
    bounds.left += 5;
    bounds.right -= 5;
    SetBkMode(draw.hDC, TRANSPARENT as i32);
    SetTextColor(
        draw.hDC,
        colorref(if disabled {
            palette.muted
        } else if selected {
            accent
        } else {
            palette.ink
        }),
    );
    DrawTextW(
        draw.hDC,
        text.as_ptr(),
        count,
        &mut bounds,
        DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX,
    );
    if (THEME..=102).contains(&id) {
        let preview = Theme::ALL[id - THEME].palette(palette.dark);
        let dpi = scale(draw.hwndItem);
        let diameter = 8 * dpi / 96;
        let center = (draw.rcItem.top + draw.rcItem.bottom) / 2;
        for (index, rgb) in [preview.focus, preview.rest].into_iter().enumerate() {
            let x = draw.rcItem.right - (10 + index as i32 * 11) * dpi / 96;
            let bounds = RECT {
                left: x - diameter / 2,
                top: center - diameter / 2,
                right: x - diameter / 2 + diameter,
                bottom: center - diameter / 2 + diameter,
            };
            ui::rounded_box(draw.hDC, bounds, rgb, rgb, diameter);
        }
    }
    if !old_font.is_null() {
        SelectObject(draw.hDC, old_font);
    }
    true
}

unsafe extern "system" fn window_proc(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match message {
        WM_ERASEBKGND => 1,
        WM_PAINT => {
            paint(window);
            0
        }
        REFRESH => {
            REFRESH_PENDING.with(|pending| pending.set(false));
            if let Err(error) = rebuild() {
                notice(&error.to_string());
            }
            0
        }
        WM_COMMAND => {
            command(window, wparam & 0xffff);
            0
        }
        WM_DRAWITEM => {
            let draw = &*(lparam as *const DRAWITEMSTRUCT);
            if draw.CtlType != ODT_BUTTON {
                return DefWindowProcW(window, message, wparam, lparam);
            }
            ui::buffered_button(draw, |buffer| {
                draw_button(buffer);
            });
            1
        }
        WM_CTLCOLORSTATIC | WM_CTLCOLOREDIT => {
            let palette = ui::palette();
            let id = GetDlgCtrlID(lparam as HWND) as usize;
            let brushes = SETTINGS.with(|state| {
                state
                    .borrow()
                    .as_ref()
                    .map(|state| (state.background, state.surface))
            });
            if let Some((background, surface)) = brushes {
                let section =
                    id == SECTION || id == NOTICE || (INTERVAL..INTERVAL + 4).contains(&id);
                SetTextColor(
                    wparam as HDC,
                    colorref(if id == NOTICE {
                        palette.muted
                    } else {
                        palette.ink
                    }),
                );
                SetBkColor(
                    wparam as HDC,
                    colorref(if section {
                        palette.background
                    } else {
                        palette.surface
                    }),
                );
                return if section { background } else { surface } as LRESULT;
            }
            DefWindowProcW(window, message, wparam, lparam)
        }
        WM_SIZE => {
            if wparam != SIZE_MINIMIZED as usize {
                let dpi = scale(window);
                if SETTINGS.with(|state| {
                    state
                        .borrow()
                        .as_ref()
                        .is_some_and(|state| state.layout_dpi != dpi)
                }) {
                    post_refresh();
                }
            }
            0
        }
        WM_ACTIVATE => {
            if wparam & 0xffff == WA_INACTIVE as usize {
                cancel_recording();
            } else {
                activated();
            }
            DefWindowProcW(window, message, wparam, lparam)
        }

        WM_DESTROY => {
            REFRESH_PENDING.with(|pending| pending.set(false));
            let state = SETTINGS.with(|state| state.borrow_mut().take());
            if let Some(state) = state {
                if state.recording.is_some() {
                    tray::resume_shortcuts();
                }
                for object in [state.font, state.background, state.surface] {
                    if !object.is_null() {
                        DeleteObject(object);
                    }
                }
            }
            0
        }
        _ => DefWindowProcW(window, message, wparam, lparam),
    }
}

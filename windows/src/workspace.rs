//! Independent timer and auxiliary workspace windows sharing one controller.
use crate::tray::{self, wide, Action};
use crate::ui::{self, tr};
use luma_windows::timer::Phase;
use std::cell::Cell;
use std::io;
use std::mem::zeroed;
use std::ptr::{null, null_mut};
use windows::Win32::Graphics::Dwm::{
    DwmSetWindowAttribute, DWMWA_CAPTION_COLOR, DWMWA_TEXT_COLOR, DWMWA_USE_IMMERSIVE_DARK_MODE,
};
use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, RECT, WPARAM};
use windows_sys::Win32::Graphics::Gdi::*;
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::Controls::{DRAWITEMSTRUCT, ODS_FOCUS, ODS_SELECTED};
use windows_sys::Win32::UI::HiDpi::{AdjustWindowRectExForDpi, GetDpiForSystem, GetDpiForWindow};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    GetKeyState, IsWindowEnabled, SetFocus, VK_CONTROL, VK_MENU, VK_SHIFT, VK_TAB,
};
use windows_sys::Win32::UI::WindowsAndMessaging::*;

const STYLE: u32 = WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN;
const NAV_ID: usize = 100;
const HEADER: i32 = 48;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Page {
    Timer,
    Analytics,
    History,
    Settings,
}

impl Page {
    const ALL: [Self; 4] = [Self::Timer, Self::Analytics, Self::History, Self::Settings];

    fn title(self) -> &'static str {
        match self {
            Self::Timer => "Timer",
            Self::Analytics => "Analytics",
            Self::History => "History",
            Self::Settings => "Settings",
        }
    }

    fn minimum(self) -> (i32, i32) {
        match self {
            Self::Timer => (430, 390),
            _ => (820, 608),
        }
    }

    fn size(self) -> (i32, i32) {
        match self {
            Self::Timer => (510, 420),
            _ => (950, 690),
        }
    }
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct LayoutKey {
    window: HWND,
    nav: HWND,
    width: i32,
    height: i32,
    dpi: i32,
}

thread_local! {
    static TIMER_WINDOW: Cell<HWND> = const { Cell::new(null_mut()) };
    static TIMER_CHILD: Cell<HWND> = const { Cell::new(null_mut()) };
    static WINDOW: Cell<HWND> = const { Cell::new(null_mut()) };
    static CHILD: Cell<HWND> = const { Cell::new(null_mut()) };
    static NAV: Cell<[HWND; 4]> = const { Cell::new([null_mut(); 4]) };
    static PAGE: Cell<Page> = const { Cell::new(Page::Analytics) };
    static REGISTERED: Cell<bool> = const { Cell::new(false) };
    static TIMER_LAYOUT: Cell<Option<LayoutKey>> = const { Cell::new(None) };
    static WORKSPACE_LAYOUT: Cell<Option<LayoutKey>> = const { Cell::new(None) };
}

pub fn handle() -> HWND {
    TIMER_WINDOW.with(Cell::get)
}

fn auxiliary() -> HWND {
    WINDOW.with(Cell::get)
}

fn is_timer(window: HWND) -> bool {
    unsafe { GetWindowLongPtrW(window, GWLP_USERDATA) == 1 }
}

fn page_for(window: HWND) -> Page {
    if is_timer(window) {
        Page::Timer
    } else {
        PAGE.with(Cell::get)
    }
}

fn child_for(window: HWND) -> HWND {
    if is_timer(window) {
        TIMER_CHILD.with(Cell::get)
    } else {
        CHILD.with(Cell::get)
    }
}

pub fn visible(window: HWND) -> bool {
    unsafe {
        let parent = GetParent(window);
        !parent.is_null() && IsWindowVisible(window) != 0 && IsIconic(parent) == 0
    }
}
fn scale(window: HWND) -> i32 {
    unsafe { GetDpiForWindow(window).max(96) as i32 }
}

unsafe fn outer_size(size: (i32, i32), dpi: u32) -> (i32, i32) {
    let (width, height) = size;
    let mut bounds = RECT {
        left: 0,
        top: 0,
        right: width * dpi as i32 / 96,
        bottom: height * dpi as i32 / 96,
    };
    AdjustWindowRectExForDpi(&mut bounds, STYLE, 0, 0, dpi);
    (bounds.right - bounds.left, bounds.bottom - bounds.top)
}

unsafe fn resize_for_page(window: HWND, page: Page, initial: bool) {
    if IsZoomed(window) != 0 {
        ShowWindow(window, SW_RESTORE);
    }
    let (width, height) = outer_size(page.size(), GetDpiForWindow(window).max(96));
    let timer = handle();
    let beside_timer = initial && page != Page::Timer && !timer.is_null() && IsIconic(timer) == 0;
    let monitor = MonitorFromWindow(
        if beside_timer { timer } else { window },
        MONITOR_DEFAULTTONEAREST,
    );
    let mut monitor_info: MONITORINFO = zeroed();
    monitor_info.cbSize = std::mem::size_of::<MONITORINFO>() as u32;
    let mut current: RECT = zeroed();
    GetWindowRect(window, &mut current);
    let (mut width, mut height) = (width, height);
    let (mut x, mut y) = (
        (current.left + current.right - width) / 2,
        (current.top + current.bottom - height) / 2,
    );
    if GetMonitorInfoW(monitor, &mut monitor_info) != 0 {
        let work = monitor_info.rcWork;
        width = width.min(work.right - work.left);
        height = height.min(work.bottom - work.top);
        if initial {
            x = (work.left + work.right - width) / 2;
            y = (work.top + work.bottom - height) / 2;
            if beside_timer {
                let mut timer_bounds: RECT = zeroed();
                GetWindowRect(timer, &mut timer_bounds);
                let mut timer_width = timer_bounds.right - timer_bounds.left;
                let timer_height = timer_bounds.bottom - timer_bounds.top;
                let gap = 12 * scale(window) / 96;
                let available = work.right - work.left;
                let (workspace_min, _) =
                    outer_size(page.minimum(), GetDpiForWindow(window).max(96));
                let (timer_min, _) =
                    outer_size(Page::Timer.minimum(), GetDpiForWindow(timer).max(96));
                if IsZoomed(timer) == 0 && timer_min + gap + workspace_min <= available {
                    timer_width = timer_width
                        .min(available - gap - workspace_min)
                        .max(timer_min);
                    width = width.min(available - gap - timer_width).max(workspace_min);
                    if timer_width != timer_bounds.right - timer_bounds.left {
                        SetWindowPos(
                            timer,
                            null_mut(),
                            timer_bounds.left,
                            timer_bounds.top,
                            timer_width,
                            timer_height,
                            SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE,
                        );
                        GetWindowRect(timer, &mut timer_bounds);
                    }
                }
                if timer_bounds.right + gap + width <= work.right {
                    x = timer_bounds.right + gap;
                } else if timer_bounds.left - gap - width >= work.left {
                    x = timer_bounds.left - gap - width;
                } else if timer_width + gap + width <= work.right - work.left {
                    x = work.right - width;
                    SetWindowPos(
                        timer,
                        null_mut(),
                        x - gap - timer_width,
                        timer_bounds.top,
                        0,
                        0,
                        SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE,
                    );
                } else if timer_height + gap + height <= work.bottom - work.top
                    && IsZoomed(timer) == 0
                {
                    y = work.bottom - height;
                    SetWindowPos(
                        timer,
                        null_mut(),
                        timer_bounds.left,
                        y - gap - timer_height,
                        0,
                        0,
                        SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE,
                    );
                } else {
                    // Keep the timer reachable even on compact displays.
                    x = work.right - width;
                    if timer_bounds.left >= x && IsZoomed(timer) == 0 {
                        SetWindowPos(
                            timer,
                            null_mut(),
                            work.left,
                            timer_bounds.top,
                            0,
                            0,
                            SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE,
                        );
                    }
                }
            }
        } else {
            x = x.clamp(work.left, (work.right - width).max(work.left));
            y = y.clamp(work.top, (work.bottom - height).max(work.top));
        }
    }
    SetWindowPos(
        window,
        null_mut(),
        x,
        y,
        width,
        height,
        SWP_NOZORDER | SWP_NOACTIVATE,
    );
}

unsafe fn page_bounds(window: HWND, page: Page) -> RECT {
    let mut bounds: RECT = zeroed();
    GetClientRect(window, &mut bounds);
    content_bounds(bounds, page, scale(window))
}

fn content_bounds(mut bounds: RECT, page: Page, dpi: i32) -> RECT {
    if page != Page::Timer {
        bounds.top = HEADER * dpi / 96;
    }
    if page == Page::Settings {
        let width = (680 * dpi / 96).min(bounds.right);
        let height = (460 * dpi / 96).min((bounds.bottom - bounds.top).max(1));
        bounds.left = (bounds.right - width) / 2;
        bounds.top += ((bounds.bottom - bounds.top - height) / 2).min(16 * dpi / 96);
        bounds.right = bounds.left + width;
        bounds.bottom = bounds.top + height;
    }
    bounds
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn content_fits_compact_and_large_desktops_at_common_dpi_scales() {
        for dpi in [96, 120, 144, 192] {
            for (width, height) in [(1280, 680), (1920, 1000), (2560, 1360), (3840, 2080)] {
                for page in Page::ALL {
                    let outer = unsafe { outer_size(page.size(), dpi as u32) };
                    let client = RECT {
                        left: 0,
                        top: 0,
                        right: outer.0.min(width) - 24 * dpi / 96,
                        bottom: outer.1.min(height) - 48 * dpi / 96,
                    };
                    let content = content_bounds(client, page, dpi);
                    assert!(content.left >= 0 && content.top >= 0);
                    assert!(content.right > content.left && content.bottom > content.top);
                    assert!(content.right <= client.right && content.bottom <= client.bottom);
                    if page == Page::Settings {
                        assert!(content.right - content.left <= 680 * dpi / 96);
                        assert!(content.bottom - content.top <= 460 * dpi / 96);
                    }
                }
            }
        }
    }
}

unsafe fn layout(window: HWND) -> bool {
    if IsIconic(window) != 0 {
        return false;
    }
    let page = page_for(window);
    let mut client: RECT = zeroed();
    GetClientRect(window, &mut client);
    let dpi = scale(window);
    let timer = is_timer(window);
    let nav = if timer {
        [null_mut(); 4]
    } else {
        NAV.with(Cell::get)
    };
    let child = child_for(window);
    let key = LayoutKey {
        window,
        nav: nav[0],
        width: client.right,
        height: client.bottom,
        dpi,
    };
    let unchanged = if timer {
        TIMER_LAYOUT.with(|layout| layout.replace(Some(key)) == Some(key))
    } else {
        WORKSPACE_LAYOUT.with(|layout| layout.replace(Some(key)) == Some(key))
    };
    if unchanged {
        return false;
    }
    let button_width = (135 * dpi / 96).min((client.right - 32 * dpi / 96).max(4) / 4);
    let start = (client.right - button_width * 3) / 2;
    for (index, button) in nav.into_iter().enumerate() {
        if !button.is_null() {
            MoveWindow(
                button,
                if index == 0 {
                    20 * dpi / 96
                } else {
                    start + button_width * (index as i32 - 1)
                },
                8 * dpi / 96,
                if index == 0 {
                    120 * dpi / 96
                } else {
                    button_width
                },
                32 * dpi / 96,
                1,
            );
            InvalidateRect(button, null(), 1);
            ShowWindow(
                button,
                if page == Page::Timer {
                    SW_HIDE
                } else {
                    SW_SHOW
                },
            );
        }
    }
    if !child.is_null() {
        let bounds = page_bounds(window, page);
        MoveWindow(
            child,
            bounds.left,
            bounds.top,
            bounds.right - bounds.left,
            bounds.bottom - bounds.top,
            1,
        );
    }
    InvalidateRect(window, null(), 0);
    true
}

unsafe fn caption(window: HWND) {
    let palette = ui::palette();
    let dark = i32::from(palette.dark);
    let color = ui::colorref(if is_timer(window) {
        if tray::snapshot().phase == Phase::Focus {
            palette.timer_focus[0]
        } else {
            palette.timer_break[0]
        }
    } else {
        palette.surface
    });
    let ink = ui::colorref(palette.ink);
    let hwnd = windows::Win32::Foundation::HWND(window);
    let _ = DwmSetWindowAttribute(
        hwnd,
        DWMWA_USE_IMMERSIVE_DARK_MODE,
        (&dark as *const i32).cast(),
        4,
    );
    let _ = DwmSetWindowAttribute(hwnd, DWMWA_CAPTION_COLOR, (&color as *const u32).cast(), 4);
    let _ = DwmSetWindowAttribute(hwnd, DWMWA_TEXT_COLOR, (&ink as *const u32).cast(), 4);
}

unsafe fn create_window(page: Page) -> io::Result<HWND> {
    let instance = GetModuleHandleW(null());
    let class_name = wide("LumaWorkspaceWindow");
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
    let (width, height) = outer_size(page.size(), GetDpiForSystem().max(96));
    let window = CreateWindowExW(
        WS_EX_APPWINDOW,
        class_name.as_ptr(),
        wide(if page == Page::Timer {
            "Luma"
        } else {
            tr("Luma — Analytics")
        })
        .as_ptr(),
        STYLE,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        width,
        height,
        null_mut(),
        null_mut(),
        instance,
        if page == Page::Timer {
            1usize as *const _
        } else {
            null()
        },
    );
    if window.is_null() {
        return Err(io::Error::last_os_error());
    }
    if page == Page::Timer {
        TIMER_WINDOW.with(|handle| handle.set(window));
        return Ok(window);
    }
    WINDOW.with(|handle| handle.set(window));
    let mut buttons = [null_mut(); 4];
    for (index, section) in Page::ALL.into_iter().enumerate() {
        buttons[index] = CreateWindowExW(
            0,
            wide("BUTTON").as_ptr(),
            wide(tr(section.title())).as_ptr(),
            WS_CHILD | WS_TABSTOP | BS_OWNERDRAW as u32,
            0,
            0,
            0,
            0,
            window,
            (NAV_ID + index) as HMENU,
            instance,
            null(),
        );
        if buttons[index].is_null() {
            DestroyWindow(window);
            return Err(io::Error::last_os_error());
        }
        ui::prepare_button(buttons[index]);
    }
    NAV.with(|nav| nav.set(buttons));
    Ok(window)
}

pub fn show(page: Page) -> io::Result<()> {
    unsafe {
        let timer = page == Page::Timer;
        let mut window = if timer { handle() } else { auxiliary() };
        let fresh = window.is_null();
        if fresh {
            if !timer {
                PAGE.with(|current| current.set(page));
            }
            window = create_window(page)?;
        }
        if IsWindowEnabled(window) == 0 {
            return Ok(());
        }
        if IsIconic(window) != 0 {
            ShowWindow(window, SW_RESTORE);
        }
        let previous = page_for(window);
        let changed = fresh || previous != page || child_for(window).is_null();
        if changed {
            let old = child_for(window);
            if !timer {
                PAGE.with(|current| current.set(page));
            }
            if fresh || (previous == Page::Timer) != (page == Page::Timer) {
                resize_for_page(window, page, fresh);
            }
            let bounds = page_bounds(window, page);
            let created = match page {
                Page::Timer => crate::window::create(window, bounds),
                Page::Analytics => crate::crystal::create(window, bounds),
                Page::History => crate::history::create(window, bounds),
                Page::Settings => crate::settings::create(window, bounds),
            };
            let child = match created {
                Ok(child) => child,
                Err(error) => {
                    if old.is_null() {
                        DestroyWindow(window);
                    } else if !timer {
                        PAGE.with(|current| current.set(previous));
                    }
                    return Err(error);
                }
            };
            if timer {
                TIMER_CHILD.with(|current| current.set(child));
            } else {
                CHILD.with(|current| current.set(child));
            }
            SetWindowPos(
                child,
                HWND_TOP,
                0,
                0,
                0,
                0,
                SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW,
            );
            if !old.is_null() {
                RedrawWindow(
                    child,
                    null(),
                    null_mut(),
                    RDW_INVALIDATE | RDW_ALLCHILDREN | RDW_UPDATENOW | RDW_ERASE,
                );
                DestroyWindow(old);
            }
        }
        if fresh {
            layout(window);
        }
        caption(window);
        if !timer {
            SetWindowTextW(
                window,
                wide(&format!("Luma — {}", tr(page.title()))).as_ptr(),
            );
        }
        ShowWindow(window, SW_SHOW);
        SetForegroundWindow(window);
        SetFocus(child_for(window));
        crate::window::refresh();
        crate::crystal::refresh(tray::analytics_revision());
        crate::history::refresh(tray::history_revision());
        if changed {
            RedrawWindow(
                window,
                null(),
                null_mut(),
                RDW_INVALIDATE | RDW_ALLCHILDREN | RDW_UPDATENOW | RDW_ERASE,
            );
        }
        Ok(())
    }
}

pub fn refresh() {
    let window = handle();
    if !window.is_null() {
        unsafe {
            caption(window);
        }
    }
}

pub fn appearance_changed() {
    unsafe {
        for window in [handle(), auxiliary()] {
            if window.is_null() {
                continue;
            }
            caption(window);
            InvalidateRect(window, null(), 1);
        }
        if !auxiliary().is_null() {
            SetWindowTextW(
                auxiliary(),
                wide(&format!("Luma — {}", tr(PAGE.with(Cell::get).title()))).as_ptr(),
            );
            for (page, button) in Page::ALL.into_iter().zip(NAV.with(Cell::get)) {
                SetWindowTextW(button, wide(tr(page.title())).as_ptr());
                InvalidateRect(button, null(), 1);
            }
        }
    }
}

unsafe fn verify_minimum_size(window: HWND, page: Page) -> io::Result<()> {
    let dpi = GetDpiForWindow(window).max(96);
    let monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
    let mut info: MONITORINFO = zeroed();
    info.cbSize = std::mem::size_of::<MONITORINFO>() as u32;
    if GetMonitorInfoW(monitor, &mut info) == 0 {
        return Err(io::Error::last_os_error());
    }
    let (width, height) = outer_size(page.minimum(), dpi);
    let width = width.min(info.rcWork.right - info.rcWork.left);
    let height = height.min(info.rcWork.bottom - info.rcWork.top);
    let mut frame: RECT = zeroed();
    GetWindowRect(window, &mut frame);
    SetWindowPos(
        window,
        null_mut(),
        frame
            .left
            .clamp(info.rcWork.left, info.rcWork.right - width),
        frame
            .top
            .clamp(info.rcWork.top, info.rcWork.bottom - height),
        width,
        height,
        SWP_NOZORDER | SWP_NOACTIVATE,
    );
    verify_page_bounds(window)
}

unsafe fn verify_page_bounds(window: HWND) -> io::Result<()> {
    let child = child_for(window);
    let mut parent: RECT = zeroed();
    let mut bounds: RECT = zeroed();
    let mut origin = windows_sys::Win32::Foundation::POINT { x: 0, y: 0 };
    GetClientRect(window, &mut parent);
    ClientToScreen(window, &mut origin);
    if child.is_null()
        || GetWindowRect(child, &mut bounds) == 0
        || bounds.left < origin.x
        || bounds.top < origin.y
        || bounds.right > origin.x + parent.right
        || bounds.bottom > origin.y + parent.bottom
        || bounds.right <= bounds.left
        || bounds.bottom <= bounds.top
    {
        return Err(io::Error::other(
            "Workspace page exceeds the visible client area",
        ));
    }
    Ok(())
}
/// Exercises actual Win32 page creation, painting, navigation and cleanup with
/// the isolated release-check controller, never the user's settings or database.
pub(crate) fn verify() -> io::Result<()> {
    show(Page::Timer)?;
    let timer = handle();
    let timer_child = child_for(timer);
    crate::projects::verify_editor(timer)?;
    unsafe {
        verify_minimum_size(timer, Page::Timer)?;
    }
    tray::perform(Action::Toggle);
    crate::window::refresh();
    show(Page::Analytics)?;
    let workspace = auxiliary();
    unsafe {
        verify_minimum_size(workspace, Page::Analytics)?;
    }
    let mut previous: HWND = null_mut();
    for page in [
        Page::Analytics,
        Page::History,
        Page::Settings,
        Page::Analytics,
    ] {
        show(page)?;
        unsafe {
            verify_page_bounds(workspace)?;
        }
        let child = child_for(workspace);
        if page == Page::Settings {
            crate::settings::verify_interval_controls(child)?;
        } else if page == Page::History {
            crate::history::verify_populated()?;
        }
        unsafe {
            if timer == workspace
                || handle() != timer
                || auxiliary() != workspace
                || child_for(timer) != timer_child
                || !visible(timer_child)
                || !visible(child)
                || GetParent(child) != workspace
                || GetParent(timer_child) != timer
                || (!previous.is_null() && IsWindow(previous) != 0 && previous != child)
            {
                return Err(io::Error::other(format!(
                    "Independent window navigation failed for {page:?}"
                )));
            }
            InvalidateRect(child, null(), 0);
            UpdateWindow(child);
            InvalidateRect(timer_child, null(), 0);
            UpdateWindow(timer_child);
            if !crate::window::has_renderer()
                || !crate::window::display_timer_active()
                || (page == Page::Analytics && !crate::crystal::has_renderer())
            {
                return Err(io::Error::other("Native rendering or timer display failed"));
            }
            if tray::snapshot().state != luma_windows::timer::RunState::Running {
                return Err(io::Error::other("Workspace interrupted the timer"));
            }
        }
        previous = child;
    }
    use luma_windows::preferences::{Appearance, Language, Theme};
    let original = tray::preferences();
    for theme in Theme::ALL {
        for appearance in [Appearance::Dark, Appearance::Light] {
            for language in [Language::English, Language::Russian] {
                let mut prefs = tray::preferences();
                prefs.theme = theme;
                prefs.appearance = appearance;
                prefs.language = language;
                tray::update_preferences(prefs).map_err(io::Error::other)?;
                for page in [Page::History, Page::Settings, Page::Analytics] {
                    show(page)?;
                    unsafe {
                        verify_page_bounds(workspace)?;
                        let child = child_for(workspace);
                        RedrawWindow(
                            child,
                            null(),
                            null_mut(),
                            RDW_INVALIDATE | RDW_ALLCHILDREN | RDW_UPDATENOW | RDW_ERASE,
                        );
                        if page == Page::Analytics && !crate::crystal::has_renderer() {
                            return Err(io::Error::other(
                                "Theme or language switch prevented analytics rendering",
                            ));
                        }
                    }
                }
            }
        }
    }
    tray::update_preferences(original).map_err(io::Error::other)?;
    unsafe {
        ShowWindow(workspace, SW_MINIMIZE);
        if !crate::window::display_timer_active() || crate::crystal::has_renderer() {
            return Err(io::Error::other(
                "Minimizing workspace affected timer or retained graphics",
            ));
        }
        show(Page::Analytics)?;
        ShowWindow(timer, SW_MINIMIZE);
        if crate::window::display_timer_active()
            || crate::window::has_renderer()
            || !visible(child_for(workspace))
        {
            return Err(io::Error::other(
                "Minimizing timer affected workspace or retained graphics",
            ));
        }
        show(Page::Timer)?;
        if !crate::window::display_timer_active() {
            return Err(io::Error::other("Timer did not resume display"));
        }
        DestroyWindow(workspace);
        if !auxiliary().is_null() || !visible(timer_child) || !crate::window::display_timer_active()
        {
            return Err(io::Error::other("Closing workspace affected timer"));
        }
        DestroyWindow(timer);
    }
    show(Page::Timer)?;
    if tray::snapshot().state != luma_windows::timer::RunState::Running {
        return Err(io::Error::other("Reopening timer interrupted the session"));
    }
    close();
    Ok(())
}
pub fn handle_message(message: &mut MSG) -> bool {
    let window = unsafe { GetAncestor(message.hwnd, GA_ROOT) };
    if window.is_null()
        || (window != handle() && window != auxiliary())
        || crate::settings::recording_active()
        || unsafe {
            IsWindowEnabled(window) == 0
                || (message.hwnd != window && IsChild(window, message.hwnd) == 0)
        }
    {
        return false;
    }
    unsafe {
        if message.message == WM_KEYDOWN
            && GetKeyState(VK_CONTROL as i32) < 0
            && GetKeyState(VK_MENU as i32) >= 0
            && GetKeyState(VK_SHIFT as i32) >= 0
        {
            if let Some(page) = message
                .wParam
                .checked_sub(0x31)
                .and_then(|index| Page::ALL.get(index))
                .copied()
            {
                select(page);
                return true;
            }
        }
        if !is_timer(window) && message.message == WM_KEYDOWN && message.wParam == VK_TAB as usize {
            return IsDialogMessageW(window, message) != 0;
        }
    }
    false
}

pub fn close() {
    unsafe {
        for window in [auxiliary(), handle()] {
            if !window.is_null() {
                DestroyWindow(window);
            }
        }
    }
}
unsafe fn draw_navigation(draw: &DRAWITEMSTRUCT) {
    let Some(page) = (draw.CtlID as usize)
        .checked_sub(NAV_ID)
        .and_then(|index| Page::ALL.get(index))
        .copied()
    else {
        return;
    };
    let palette = ui::palette();
    let selected = PAGE.with(Cell::get) == page || draw.itemState & ODS_SELECTED != 0;
    let mut bounds = draw.rcItem;
    let background = CreateSolidBrush(ui::colorref(palette.surface));
    FillRect(draw.hDC, &bounds, background);
    DeleteObject(background);
    InflateRect(&mut bounds, -2, -1);
    let fill = if selected {
        palette.focus
    } else {
        palette.background
    };
    let dpi = scale(auxiliary());
    let border = if draw.itemState & ODS_FOCUS != 0 {
        palette.ink
    } else {
        fill
    };
    ui::rounded_box(draw.hDC, bounds, fill, border, 14 * dpi / 96);
    let navigation_font = CreateFontW(
        -13 * dpi / 96,
        0,
        0,
        0,
        500,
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
    let font = SelectObject(draw.hDC, navigation_font);
    SetBkMode(draw.hDC, TRANSPARENT as i32);
    SetTextColor(
        draw.hDC,
        ui::colorref(if selected {
            palette.control_ink()
        } else {
            palette.ink
        }),
    );
    DrawTextW(
        draw.hDC,
        wide(tr(page.title())).as_ptr(),
        -1,
        &mut bounds,
        DT_CENTER | DT_VCENTER | DT_SINGLELINE,
    );
    SelectObject(draw.hDC, font);
    DeleteObject(navigation_font);
}

fn select(page: Page) {
    match page {
        Page::Timer => {
            if let Err(error) = show(page) {
                tray::show_error(&error.to_string());
            }
        }
        Page::Analytics => tray::perform(Action::Analytics),
        Page::History => tray::perform(Action::History),
        Page::Settings => tray::perform(Action::Settings),
    }
}

unsafe extern "system" fn window_proc(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match message {
        WM_NCCREATE => {
            let create = &*(lparam as *const CREATESTRUCTW);
            SetWindowLongPtrW(window, GWLP_USERDATA, create.lpCreateParams as isize);
            DefWindowProcW(window, message, wparam, lparam)
        }
        WM_PAINT => {
            let mut paint: PAINTSTRUCT = zeroed();
            let dc = BeginPaint(window, &mut paint);
            let palette = ui::palette();
            let brush = CreateSolidBrush(ui::colorref(palette.background));
            FillRect(dc, &paint.rcPaint, brush);
            DeleteObject(brush);
            if !is_timer(window) {
                let mut header: RECT = zeroed();
                GetClientRect(window, &mut header);
                header.bottom = HEADER * scale(window) / 96;
                let brush = CreateSolidBrush(ui::colorref(palette.surface));
                FillRect(dc, &header, brush);
                DeleteObject(brush);
            }
            EndPaint(window, &paint);
            0
        }
        WM_ERASEBKGND => 1,
        WM_DRAWITEM => {
            ui::buffered_button(&*(lparam as *const DRAWITEMSTRUCT), |draw| {
                draw_navigation(draw)
            });
            1
        }
        WM_COMMAND if (NAV_ID..NAV_ID + 4).contains(&(wparam & 0xffff)) => {
            select(Page::ALL[(wparam & 0xffff) - NAV_ID]);
            0
        }
        WM_GETMINMAXINFO => {
            let page = page_for(window);
            let (mut width, mut height) =
                outer_size(page.minimum(), GetDpiForWindow(window).max(96));
            let monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
            let mut info: MONITORINFO = zeroed();
            info.cbSize = std::mem::size_of::<MONITORINFO>() as u32;
            if GetMonitorInfoW(monitor, &mut info) != 0 {
                width = width.min(info.rcWork.right - info.rcWork.left);
                height = height.min(info.rcWork.bottom - info.rcWork.top);
            }
            let limits = &mut *(lparam as *mut MINMAXINFO);
            limits.ptMinTrackSize.x = width;
            limits.ptMinTrackSize.y = height;
            0
        }
        WM_SIZE => {
            let child = child_for(window);
            if wparam == SIZE_MINIMIZED as usize {
                if !child.is_null() {
                    SendMessageW(child, WM_SIZE, wparam, 0);
                }
                if !is_timer(window) {
                    crate::settings::cancel_recording();
                }
                if is_timer(window) {
                    TIMER_LAYOUT.with(|layout| layout.set(None));
                } else {
                    WORKSPACE_LAYOUT.with(|layout| layout.set(None));
                }
            } else if layout(window) {
                crate::window::refresh();
                crate::crystal::refresh(tray::analytics_revision());
            }
            0
        }
        WM_DPICHANGED => {
            let frame = &*(lparam as *const RECT);
            SetWindowPos(
                window,
                null_mut(),
                frame.left,
                frame.top,
                frame.right - frame.left,
                frame.bottom - frame.top,
                SWP_NOZORDER | SWP_NOACTIVATE,
            );
            layout(window);
            if !is_timer(window) {
                crate::settings::post_refresh();
                crate::history::dpi_changed();
            }
            0
        }
        WM_ACTIVATE if !is_timer(window) => {
            if wparam & 0xffff == WA_INACTIVE as usize {
                crate::settings::cancel_recording();
            } else {
                crate::settings::activated();
                crate::crystal::refresh(tray::analytics_revision());
            }
            DefWindowProcW(window, message, wparam, lparam)
        }
        WM_TIMECHANGE => {
            let child = child_for(window);
            if !child.is_null() {
                SendMessageW(child, message, wparam, lparam);
            }
            0
        }
        WM_CLOSE
            if !tray::has_tray_icon()
                && (if is_timer(window) {
                    auxiliary()
                } else {
                    handle()
                })
                .is_null() =>
        {
            tray::request_quit();
            0
        }
        WM_DESTROY => {
            if is_timer(window) {
                crate::projects::close();
                TIMER_CHILD.with(|child| child.set(null_mut()));
                TIMER_WINDOW.with(|handle| handle.set(null_mut()));
                TIMER_LAYOUT.with(|layout| layout.set(None));
            } else {
                CHILD.with(|child| child.set(null_mut()));
                NAV.with(|nav| nav.set([null_mut(); 4]));
                WINDOW.with(|handle| handle.set(null_mut()));
                WORKSPACE_LAYOUT.with(|layout| layout.set(None));
                PAGE.with(|page| page.set(Page::Analytics));
            }
            0
        }
        _ => DefWindowProcW(window, message, wparam, lparam),
    }
}

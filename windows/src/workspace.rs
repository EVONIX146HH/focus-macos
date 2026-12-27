//! The single taskbar window. Only the selected page owns controls and render resources.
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

thread_local! {
    static WINDOW: Cell<HWND> = const { Cell::new(null_mut()) };
    static CHILD: Cell<HWND> = const { Cell::new(null_mut()) };
    static NAV: Cell<[HWND; 4]> = const { Cell::new([null_mut(); 4]) };
    static PAGE: Cell<Page> = const { Cell::new(Page::Timer) };
    static REGISTERED: Cell<bool> = const { Cell::new(false) };
}

pub fn handle() -> HWND {
    WINDOW.with(Cell::get)
}

pub fn visible(window: HWND) -> bool {
    unsafe {
        let parent = handle();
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
    let monitor = MonitorFromWindow(window, MONITOR_DEFAULTTONEAREST);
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
    let dpi = scale(window);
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

unsafe fn layout(window: HWND) {
    if IsIconic(window) != 0 {
        return;
    }
    let page = PAGE.with(Cell::get);
    let mut client: RECT = zeroed();
    GetClientRect(window, &mut client);
    let dpi = scale(window);
    let button_width = (135 * dpi / 96).min((client.right - 32 * dpi / 96).max(4) / 4);
    let start = (client.right - button_width * 3) / 2;
    for (index, button) in NAV.with(Cell::get).into_iter().enumerate() {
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
    let child = CHILD.with(Cell::get);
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
}

unsafe fn caption(window: HWND) {
    let palette = ui::palette();
    let dark = i32::from(palette.dark);
    let color = ui::colorref(if PAGE.with(Cell::get) == Page::Timer {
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
        wide("Luma").as_ptr(),
        STYLE,
        CW_USEDEFAULT,
        CW_USEDEFAULT,
        width,
        height,
        null_mut(),
        null_mut(),
        instance,
        null(),
    );
    if window.is_null() {
        return Err(io::Error::last_os_error());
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
    }
    NAV.with(|nav| nav.set(buttons));
    Ok(window)
}

pub fn show(page: Page) -> io::Result<()> {
    unsafe {
        let mut window = handle();
        let fresh = window.is_null();
        if fresh {
            window = create_window(page)?;
        }
        if IsWindowEnabled(window) == 0 {
            return Ok(());
        }
        if IsIconic(window) != 0 {
            ShowWindow(window, SW_RESTORE);
        }
        let previous = PAGE.with(Cell::get);
        if fresh || previous != page || CHILD.with(Cell::get).is_null() {
            let old = CHILD.with(|child| child.replace(null_mut()));
            if !old.is_null() {
                DestroyWindow(old);
            }
            PAGE.with(|current| current.set(page));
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
                    DestroyWindow(window);
                    return Err(error);
                }
            };
            CHILD.with(|current| current.set(child));
            ShowWindow(child, SW_SHOW);
        }
        layout(window);
        caption(window);
        ShowWindow(window, SW_SHOW);
        SetForegroundWindow(window);
        SetFocus(CHILD.with(Cell::get));
        crate::window::refresh();
        crate::crystal::refresh(tray::analytics_revision());
        crate::history::refresh(tray::history_revision());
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
    let window = handle();
    if !window.is_null() {
        unsafe {
            caption(window);
            for (page, button) in Page::ALL.into_iter().zip(NAV.with(Cell::get)) {
                SetWindowTextW(button, wide(tr(page.title())).as_ptr());
                InvalidateRect(button, null(), 1);
            }
            InvalidateRect(window, null(), 1);
        }
    }
}

/// Exercises actual Win32 page creation, painting, navigation and cleanup with
/// the isolated release-check controller, never the user's settings or database.
pub(crate) fn verify() -> io::Result<()> {
    show(Page::Timer)?;
    let root = handle();
    let mut previous: HWND = null_mut();
    tray::perform(Action::Toggle);
    crate::window::refresh();
    let pages = [
        Page::Timer,
        Page::Analytics,
        Page::History,
        Page::Settings,
        Page::Timer,
    ];
    for page in pages {
        show(page)?;
        let child = CHILD.with(Cell::get);
        unsafe {
            if root != handle()
                || child.is_null()
                || GetParent(child) != root
                || !visible(child)
                || !GetParent(root).is_null()
                || GetWindowLongPtrW(root, GWL_EXSTYLE) & WS_EX_APPWINDOW as isize == 0
                || (!previous.is_null() && IsWindow(previous) != 0)
            {
                return Err(io::Error::other(format!(
                    "Workspace navigation failed for {page:?}"
                )));
            }
            InvalidateRect(child, null(), 0);
            UpdateWindow(child);
            if (page == Page::Timer && !crate::window::has_renderer())
                || (page == Page::Analytics && !crate::crystal::has_renderer())
            {
                return Err(io::Error::other(format!(
                    "Native rendering failed for {page:?}"
                )));
            }
        }
        if tray::snapshot().state != luma_windows::timer::RunState::Running {
            return Err(io::Error::other(
                "Switching workspace pages interrupted the timer",
            ));
        }
        previous = child;
    }
    unsafe {
        if !crate::window::display_timer_active() {
            return Err(io::Error::other(
                "The visible timer did not start its display timer",
            ));
        }
        ShowWindow(root, SW_MINIMIZE);
        if crate::window::display_timer_active() || crate::window::has_renderer() {
            return Err(io::Error::other(
                "Minimizing the workspace did not release timer resources",
            ));
        }
        show(Page::Timer)?;
        if handle() != root || !crate::window::display_timer_active() {
            return Err(io::Error::other(
                "Restoring the workspace did not resume the display timer",
            ));
        }
    }
    close();
    if !handle().is_null() {
        return Err(io::Error::other("The workspace window did not close"));
    }
    show(Page::Timer)?;
    if tray::snapshot().state != luma_windows::timer::RunState::Running {
        return Err(io::Error::other(
            "Reopening the workspace interrupted the timer",
        ));
    }
    close();
    Ok(())
}

pub fn handle_message(message: &mut MSG) -> bool {
    let window = handle();
    if window.is_null()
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
        if PAGE.with(Cell::get) != Page::Timer
            && message.message == WM_KEYDOWN
            && message.wParam == VK_TAB as usize
        {
            return IsDialogMessageW(window, message) != 0;
        }
    }
    false
}

pub fn close() {
    let window = handle();
    if !window.is_null() {
        unsafe {
            DestroyWindow(window);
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
    let selected = PAGE.with(Cell::get) == page;
    let mut bounds = draw.rcItem;
    let background = CreateSolidBrush(ui::colorref(palette.surface));
    FillRect(draw.hDC, &bounds, background);
    DeleteObject(background);
    InflateRect(&mut bounds, -2, -1);
    let brush = CreateSolidBrush(ui::colorref(
        if selected || draw.itemState & ODS_SELECTED != 0 {
            palette.focus
        } else {
            palette.background
        },
    ));
    let old_brush = SelectObject(draw.hDC, brush);
    let old_pen = SelectObject(draw.hDC, GetStockObject(NULL_PEN));
    RoundRect(
        draw.hDC,
        bounds.left,
        bounds.top,
        bounds.right,
        bounds.bottom,
        14,
        14,
    );
    SelectObject(draw.hDC, old_pen);
    SelectObject(draw.hDC, old_brush);
    DeleteObject(brush);
    let font = SelectObject(draw.hDC, GetStockObject(DEFAULT_GUI_FONT));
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
        wide(&if page == Page::Timer {
            format!("‹  {}", tr(page.title()))
        } else {
            tr(page.title()).to_owned()
        })
        .as_ptr(),
        -1,
        &mut bounds,
        DT_CENTER | DT_VCENTER | DT_SINGLELINE,
    );
    SelectObject(draw.hDC, font);
    if draw.itemState & ODS_FOCUS != 0 {
        DrawFocusRect(draw.hDC, &bounds);
    }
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
        WM_PAINT => {
            let mut paint: PAINTSTRUCT = zeroed();
            let dc = BeginPaint(window, &mut paint);
            let palette = ui::palette();
            let brush = CreateSolidBrush(ui::colorref(palette.background));
            FillRect(dc, &paint.rcPaint, brush);
            DeleteObject(brush);
            if PAGE.with(Cell::get) != Page::Timer {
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
            draw_navigation(&*(lparam as *const DRAWITEMSTRUCT));
            1
        }
        WM_COMMAND if (NAV_ID..NAV_ID + 4).contains(&(wparam & 0xffff)) => {
            select(Page::ALL[(wparam & 0xffff) - NAV_ID]);
            0
        }
        WM_GETMINMAXINFO => {
            let page = PAGE.with(Cell::get);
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
            let child = CHILD.with(Cell::get);
            if wparam == SIZE_MINIMIZED as usize {
                if !child.is_null() {
                    SendMessageW(child, WM_SIZE, wparam, 0);
                }
                crate::settings::cancel_recording();
            } else {
                layout(window);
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
            crate::settings::post_refresh();
            crate::history::appearance_changed();
            0
        }
        WM_ACTIVATE => {
            if wparam & 0xffff == WA_INACTIVE as usize {
                crate::settings::cancel_recording();
            } else {
                crate::settings::activated();
                crate::crystal::refresh(tray::analytics_revision());
            }
            DefWindowProcW(window, message, wparam, lparam)
        }
        WM_TIMECHANGE => {
            let child = CHILD.with(Cell::get);
            if !child.is_null() {
                SendMessageW(child, message, wparam, lparam);
            }
            0
        }
        WM_CLOSE if !tray::has_tray_icon() => {
            tray::request_quit();
            0
        }
        WM_DESTROY => {
            crate::projects::close();
            let child = CHILD.with(|child| child.replace(null_mut()));
            if !child.is_null() {
                DestroyWindow(child);
            }
            NAV.with(|nav| nav.set([null_mut(); 4]));
            WINDOW.with(|handle| handle.set(null_mut()));
            PAGE.with(|page| page.set(Page::Timer));
            0
        }
        _ => DefWindowProcW(window, message, wparam, lparam),
    }
}

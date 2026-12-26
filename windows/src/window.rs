use crate::renderer::{enabled, Layout, Renderer, CONTROLS};
use crate::tray::{self, Action};
use crate::ui::{self, tr};
use luma_windows::timer::{Phase, RunState};
use std::cell::{Cell, RefCell};
use std::io;
use std::mem::{size_of, zeroed};
use std::ptr::{null, null_mut};
use windows::Win32::Graphics::Dwm::{
    DwmSetWindowAttribute, DWMWA_CAPTION_COLOR, DWMWA_TEXT_COLOR, DWMWA_USE_IMMERSIVE_DARK_MODE,
};
use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, RECT, WPARAM};
use windows_sys::Win32::Graphics::Gdi::{
    BeginPaint, CreateSolidBrush, DeleteObject, DrawTextW, EndPaint, FillRect, InvalidateRect,
    SetBkMode, SetTextColor, DT_CENTER, DT_SINGLELINE, DT_VCENTER, PAINTSTRUCT, TRANSPARENT,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::Controls::WM_MOUSELEAVE;
use windows_sys::Win32::UI::HiDpi::{AdjustWindowRectExForDpi, GetDpiForSystem, GetDpiForWindow};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::*;
use windows_sys::Win32::UI::WindowsAndMessaging::*;

const DISPLAY_TIMER: usize = 1;
const STYLE: u32 = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX;

#[derive(Default)]
struct View {
    renderer: Option<Renderer>,
    hovered: Option<usize>,
    pressed: Option<usize>,
    focused: Option<usize>,
    tracking_mouse: bool,
    display_timer: bool,
}

thread_local! {
    static WINDOW: Cell<HWND> = const { Cell::new(null_mut()) };
    static REGISTERED: Cell<bool> = const { Cell::new(false) };
    static VIEW: RefCell<View> = RefCell::new(View::default());
}

fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain(Some(0)).collect()
}

pub fn show() -> io::Result<()> {
    unsafe {
        let existing = WINDOW.with(Cell::get);
        if !existing.is_null() {
            if IsIconic(existing) != 0 {
                ShowWindow(existing, SW_RESTORE);
            } else {
                ShowWindow(existing, SW_SHOW);
            }
            SetForegroundWindow(existing);
            refresh();
            return Ok(());
        }

        let instance = GetModuleHandleW(null());
        let class_name = wide("LumaMainWindow");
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

        let dpi = GetDpiForSystem().max(96);
        let mut frame = RECT {
            left: 0,
            top: 0,
            right: (510 * dpi / 96) as i32,
            bottom: (400 * dpi / 96) as i32,
        };
        if AdjustWindowRectExForDpi(&mut frame, STYLE, 0, 0, dpi) == 0 {
            return Err(io::Error::last_os_error());
        }
        let window = CreateWindowExW(
            0,
            class_name.as_ptr(),
            wide("Luma").as_ptr(),
            STYLE,
            CW_USEDEFAULT,
            CW_USEDEFAULT,
            frame.right - frame.left,
            frame.bottom - frame.top,
            null_mut(),
            null_mut(),
            instance,
            null(),
        );
        if window.is_null() {
            return Err(io::Error::last_os_error());
        }
        WINDOW.with(|handle| handle.set(window));
        style_caption(window);
        ShowWindow(window, SW_SHOW);
        SetForegroundWindow(window);
        refresh();
        Ok(())
    }
}

unsafe fn style_caption(window: HWND) {
    let hwnd = windows::Win32::Foundation::HWND(window);
    let palette = ui::palette();
    let dark: i32 = i32::from(palette.dark);
    let caption = ui::colorref(if tray::snapshot().phase == Phase::Focus {
        palette.timer_focus[0]
    } else {
        palette.timer_break[0]
    });
    let ink = ui::colorref(palette.ink);
    let _ = DwmSetWindowAttribute(
        hwnd,
        DWMWA_USE_IMMERSIVE_DARK_MODE,
        (&dark as *const i32).cast(),
        4,
    );
    let _ = DwmSetWindowAttribute(
        hwnd,
        DWMWA_CAPTION_COLOR,
        (&caption as *const u32).cast(),
        4,
    );
    let _ = DwmSetWindowAttribute(hwnd, DWMWA_TEXT_COLOR, (&ink as *const u32).cast(), 4);
}

pub fn appearance_changed() {
    VIEW.with(|view| view.borrow_mut().renderer = None);
    refresh();
}

pub fn close() {
    let window = WINDOW.with(Cell::get);
    if !window.is_null() {
        unsafe {
            DestroyWindow(window);
        }
    }
}

pub(crate) fn handle() -> HWND {
    WINDOW.with(Cell::get)
}

pub fn refresh() {
    let window = WINDOW.with(Cell::get);
    if !window.is_null() {
        unsafe {
            refresh_window(window);
            style_caption(window);
        }
    }
}

unsafe fn refresh_window(window: HWND) {
    let visible = IsWindowVisible(window) != 0 && IsIconic(window) == 0;
    let running = visible && tray::snapshot().state == RunState::Running;
    let active = VIEW.with(|view| view.borrow().display_timer);
    if running && !active {
        let scheduled = SetTimer(window, DISPLAY_TIMER, 1000, None) != 0;
        VIEW.with(|view| view.borrow_mut().display_timer = scheduled);
    } else if active && !running {
        KillTimer(window, DISPLAY_TIMER);
        VIEW.with(|view| view.borrow_mut().display_timer = false);
    }
    if visible {
        let snapshot = tray::snapshot();
        VIEW.with(|view| {
            let mut view = view.borrow_mut();
            let pending = tray::pending_save();
            if view
                .focused
                .is_some_and(|index| !enabled(index, snapshot, pending))
            {
                view.focused = Some(if pending { 8 } else { 4 });
            }
        });
        InvalidateRect(window, null(), 0);
    }
}

unsafe fn client_layout(window: HWND) -> Option<(Layout, u32, u32, f32)> {
    let mut bounds: RECT = zeroed();
    if GetClientRect(window, &mut bounds) == 0 || bounds.right <= 0 || bounds.bottom <= 0 {
        return None;
    }
    let dpi = GetDpiForWindow(window).max(96) as f32;
    let (width, height) = (bounds.right as u32, bounds.bottom as u32);
    Some((
        Layout::new(width as f32 * 96.0 / dpi, height as f32 * 96.0 / dpi),
        width,
        height,
        dpi,
    ))
}

unsafe fn control_at(window: HWND, lparam: LPARAM) -> Option<usize> {
    let (layout, _, _, dpi) = client_layout(window)?;
    let x = lparam as i16 as f32 * 96.0 / dpi;
    let y = (lparam >> 16) as i16 as f32 * 96.0 / dpi;
    layout.control_at(x, y, tray::snapshot(), tray::pending_save())
}

unsafe fn paint(window: HWND) {
    let mut paint: PAINTSTRUCT = zeroed();
    let dc = BeginPaint(window, &mut paint);
    let success = if let Some((layout, width, height, dpi)) = client_layout(window) {
        VIEW.with(|view| {
            let mut view = view.borrow_mut();
            // Retry once with a fresh render target after a device-loss or resize error.
            for _ in 0..2 {
                if view.renderer.is_none() {
                    view.renderer =
                        Renderer::new(windows::Win32::Foundation::HWND(window), width, height, dpi)
                            .ok();
                }
                if let Some(renderer) = &view.renderer {
                    let result = renderer.resize(width, height, dpi).and_then(|_| {
                        let project = tray::selected_project();
                        renderer.draw(
                            layout,
                            tray::snapshot(),
                            view.hovered,
                            view.pressed,
                            view.focused,
                            project.as_ref(),
                            !tray::can_select_project(),
                            tray::pending_save(),
                        )
                    });
                    if result.is_ok() {
                        return true;
                    }
                }
                view.renderer = None;
            }
            false
        })
    } else {
        true
    };
    if !success && !dc.is_null() {
        let brush = CreateSolidBrush(0x2d1a21);
        if !brush.is_null() {
            FillRect(dc, &paint.rcPaint, brush);
            DeleteObject(brush);
        }
        let mut bounds: RECT = zeroed();
        GetClientRect(window, &mut bounds);
        SetBkMode(dc, TRANSPARENT as i32);
        SetTextColor(dc, 0xe9f5ff);
        DrawTextW(
            dc,
            wide(tr("Luma could not initialize Direct2D.")).as_ptr(),
            -1,
            &mut bounds,
            DT_CENTER | DT_VCENTER | DT_SINGLELINE,
        );
    }
    EndPaint(window, &paint);
}

fn tab_focus(backwards: bool) {
    let snapshot = tray::snapshot();
    let pending = tray::pending_save();
    VIEW.with(|view| {
        let mut view = view.borrow_mut();
        let count = CONTROLS.len();
        let start = view
            .focused
            .unwrap_or(if backwards { 0 } else { count - 1 });
        view.focused = (1..=count)
            .map(|offset| {
                if backwards {
                    (start + count - offset) % count
                } else {
                    (start + offset) % count
                }
            })
            .find(|index| enabled(*index, snapshot, pending));
    });
}

unsafe fn key_down(window: HWND, key: u16, lparam: LPARAM) -> bool {
    if ui::global_modifier_pressed() {
        return false;
    }
    if key == VK_TAB {
        tab_focus(GetKeyState(VK_SHIFT as i32) < 0);
        InvalidateRect(window, null(), 0);
        return true;
    }
    let action = match key {
        VK_SPACE | VK_RETURN => {
            let focused = VIEW.with(|view| view.borrow().focused);
            let pending = tray::pending_save();
            focused
                .filter(|index| enabled(*index, tray::snapshot(), pending))
                .map(|index| CONTROLS[index])
                .or(Some(if pending {
                    Action::Retry
                } else {
                    Action::Toggle
                }))
        }
        0x52 => Some(Action::Reset),
        0x53 => Some(Action::Skip),
        0x50 => Some(Action::Projects),
        0x48 => Some(Action::History),
        0x41 => Some(Action::Analytics),
        0x47 => Some(Action::Settings),
        0x31 => Some(Action::Select(Phase::Focus)),
        0x32 => Some(Action::Select(Phase::ShortBreak)),
        0x33 => Some(Action::Select(Phase::LongBreak)),
        _ => None,
    };
    if let Some(action) = action {
        if (lparam & (1 << 30)) == 0 {
            tray::perform(action);
        }
        return true;
    }
    false
}

unsafe extern "system" fn window_proc(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match message {
        WM_PAINT => {
            paint(window);
            0
        }
        WM_ERASEBKGND => 1,
        WM_TIMER if wparam == DISPLAY_TIMER => {
            InvalidateRect(window, null(), 0);
            0
        }
        WM_SIZE => {
            if wparam == SIZE_MINIMIZED as usize {
                VIEW.with(|view| view.borrow_mut().renderer = None);
            }
            refresh_window(window);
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
            refresh_window(window);
            0
        }
        WM_MOUSEMOVE => {
            let hit = control_at(window, lparam);
            let (changed, needs_tracking) = VIEW.with(|view| {
                let mut view = view.borrow_mut();
                let changed = view.hovered != hit;
                let needs_tracking = !view.tracking_mouse;
                view.hovered = hit;
                (changed, needs_tracking)
            });
            if needs_tracking {
                let mut tracking = TRACKMOUSEEVENT {
                    cbSize: size_of::<TRACKMOUSEEVENT>() as u32,
                    dwFlags: TME_LEAVE,
                    hwndTrack: window,
                    dwHoverTime: 0,
                };
                let tracking = TrackMouseEvent(&mut tracking) != 0;
                VIEW.with(|view| view.borrow_mut().tracking_mouse = tracking);
            }
            if changed {
                InvalidateRect(window, null(), 0);
            }
            0
        }
        WM_MOUSELEAVE => {
            VIEW.with(|view| {
                let mut view = view.borrow_mut();
                view.tracking_mouse = false;
                view.hovered = None;
            });
            InvalidateRect(window, null(), 0);
            0
        }
        WM_LBUTTONDOWN => {
            let hit = control_at(window, lparam);
            VIEW.with(|view| {
                let mut view = view.borrow_mut();
                view.pressed = hit;
                view.focused = None;
            });
            if hit.is_some() {
                SetFocus(window);
                SetCapture(window);
            }
            InvalidateRect(window, null(), 0);
            0
        }
        WM_LBUTTONUP => {
            let hit = control_at(window, lparam);
            let pressed = VIEW.with(|view| view.borrow_mut().pressed.take());
            if let Some(index) = pressed {
                ReleaseCapture();
                if Some(index) == hit {
                    tray::perform(CONTROLS[index]);
                }
            }
            InvalidateRect(window, null(), 0);
            0
        }
        WM_CAPTURECHANGED | WM_KILLFOCUS => {
            VIEW.with(|view| {
                let mut view = view.borrow_mut();
                view.pressed = None;
                if message == WM_KILLFOCUS {
                    view.focused = None;
                }
            });
            InvalidateRect(window, null(), 0);
            0
        }
        WM_KEYDOWN if key_down(window, wparam as u16, lparam) => 0,
        WM_DESTROY => {
            KillTimer(window, DISPLAY_TIMER);
            VIEW.with(|view| *view.borrow_mut() = View::default());
            WINDOW.with(|handle| handle.set(null_mut()));
            0
        }
        _ => DefWindowProcW(window, message, wparam, lparam),
    }
}

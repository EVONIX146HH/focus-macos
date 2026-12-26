use crate::crystal_view::{CrystalRenderer, DashboardData, Hit, Layout};
use crate::tray::{self, wide};
use crate::ui::{self, tr};
use chrono::Local;
use luma_windows::analytics::{self, AnalyticsSegment, Period, Range};
use std::cell::{Cell, RefCell};
use std::io;
use std::mem::{size_of, zeroed};
use std::ptr::{null, null_mut};
use windows::Win32::Graphics::Dwm::{
    DwmSetWindowAttribute, DWMWA_CAPTION_COLOR, DWMWA_TEXT_COLOR, DWMWA_USE_IMMERSIVE_DARK_MODE,
};
use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, POINT, RECT, WPARAM};
use windows_sys::Win32::Graphics::Gdi::{
    BeginPaint, CreateSolidBrush, DeleteObject, DrawTextW, EndPaint, FillRect, InvalidateRect,
    ScreenToClient, SetBkMode, SetTextColor, DT_CENTER, DT_SINGLELINE, DT_VCENTER, PAINTSTRUCT,
    TRANSPARENT,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::Controls::WM_MOUSELEAVE;
use windows_sys::Win32::UI::HiDpi::{AdjustWindowRectExForDpi, GetDpiForSystem, GetDpiForWindow};
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    TrackMouseEvent, TME_LEAVE, TRACKMOUSEEVENT, VK_F5, VK_HOME, VK_LEFT, VK_RIGHT,
};
use windows_sys::Win32::UI::WindowsAndMessaging::*;

const STYLE: u32 = WS_OVERLAPPEDWINDOW;

struct Dashboard {
    window: HWND,
    data: DashboardData,
    loaded_range: Option<Range>,
    cached_segments: Vec<AnalyticsSegment>,
    revision: Option<u64>,
    renderer: Option<CrystalRenderer>,
    tracking_mouse: bool,
}

thread_local! {
    static DASHBOARD: RefCell<Option<Dashboard>> = const { RefCell::new(None) };
    static REGISTERED: Cell<bool> = const { Cell::new(false) };
}

pub fn show() -> io::Result<()> {
    unsafe {
        let existing = DASHBOARD.with(|dashboard| {
            dashboard
                .borrow()
                .as_ref()
                .map(|dashboard| dashboard.window)
        });
        if let Some(window) = existing {
            ShowWindow(
                window,
                if IsIconic(window) != 0 {
                    SW_RESTORE
                } else {
                    SW_SHOW
                },
            );
            SetForegroundWindow(window);
            reload(false);
            return Ok(());
        }
        let instance = GetModuleHandleW(null());
        let class_name = wide("LumaCrystalWindow");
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
            right: (950 * dpi / 96) as i32,
            bottom: (640 * dpi / 96) as i32,
        };
        if AdjustWindowRectExForDpi(&mut frame, STYLE, 0, 0, dpi) == 0 {
            return Err(io::Error::last_os_error());
        }
        let window = CreateWindowExW(
            0,
            class_name.as_ptr(),
            wide(tr("Luma — Analytics")).as_ptr(),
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
        style_caption(window);
        DASHBOARD.with(|dashboard| {
            *dashboard.borrow_mut() = Some(Dashboard {
                window,
                data: DashboardData::new(Local::now().date_naive()),
                loaded_range: None,
                cached_segments: Vec::new(),
                revision: None,
                renderer: None,
                tracking_mouse: false,
            })
        });
        reload(true);
        ShowWindow(window, SW_SHOW);
        SetForegroundWindow(window);
        Ok(())
    }
}

unsafe fn style_caption(window: HWND) {
    let hwnd = windows::Win32::Foundation::HWND(window);
    let palette = ui::palette();
    let dark = i32::from(palette.dark);
    let caption = ui::colorref(palette.surface);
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
    SetWindowTextW(window, wide(tr("Luma — Analytics")).as_ptr());
}

pub fn appearance_changed() {
    let window = DASHBOARD.with(|dashboard| {
        let mut dashboard = dashboard.borrow_mut();
        let dashboard = dashboard.as_mut()?;
        dashboard.renderer = None;
        Some(dashboard.window)
    });
    if let Some(window) = window {
        unsafe {
            style_caption(window);
            InvalidateRect(window, null(), 0);
        }
    }
}

pub fn close() {
    let window = DASHBOARD.with(|dashboard| {
        dashboard
            .borrow()
            .as_ref()
            .map(|dashboard| dashboard.window)
    });
    if let Some(window) = window {
        unsafe {
            DestroyWindow(window);
        }
    }
}

/// Refresh only a visible dashboard whose source data or local date changed.
pub fn refresh(revision: u64) {
    let active = DASHBOARD.with(|dashboard| {
        dashboard
            .borrow()
            .as_ref()
            .map(|dashboard| (dashboard.window, dashboard.revision, dashboard.data.today))
    });
    let Some((window, loaded_revision, loaded_date)) = active else {
        return;
    };
    if (unsafe { IsWindowVisible(window) != 0 && IsIconic(window) == 0 })
        && (loaded_revision != Some(revision) || loaded_date != Local::now().date_naive())
    {
        reload(false);
    }
}

fn reload(force: bool) {
    let revision = tray::analytics_revision();
    let today = Local::now().date_naive();
    DASHBOARD.with(|dashboard| {
        let mut dashboard = dashboard.borrow_mut();
        let Some(dashboard) = dashboard.as_mut() else {
            return;
        };
        let changed = dashboard.revision != Some(revision);
        if changed || force {
            dashboard.data.projects = tray::projects();
        }
        dashboard.data.today = today;
        dashboard.data.hover = None;
        let selection = dashboard.data.selection;
        let result = (|| {
            let source = analytics::source_interval(selection, &Local)?;
            // Day/week/month changes and project filters within the cached year
            // recalculate from memory without repeating the source SQL query.
            if force
                || changed
                || !dashboard
                    .loaded_range
                    .is_some_and(|range| range.covers(source))
            {
                dashboard.cached_segments = tray::analytics_segments(source).ok()?;
                dashboard.loaded_range = Some(source);
            }
            analytics::report(
                &dashboard.cached_segments,
                selection,
                dashboard.data.filter,
                &Local,
                today,
            )
        })();
        dashboard.revision = Some(revision);
        dashboard.data.failed = result.is_none();
        if result.is_none() {
            dashboard.loaded_range = None;
            dashboard.cached_segments.clear();
        }
        dashboard.data.report = result;
        unsafe {
            if let Some((layout, _, _, _)) = client_layout(dashboard.window) {
                clamp_scroll(layout, &mut dashboard.data);
            }
            InvalidateRect(dashboard.window, null(), 0);
        }
    });
}

fn clamp_scroll(layout: Layout, data: &mut DashboardData) {
    data.sidebar_offset = data
        .sidebar_offset
        .min((data.projects.len() + 2).saturating_sub(layout.sidebar_visible()));
    let total = data
        .report
        .as_ref()
        .map_or(0, |report| report.projects.len());
    data.breakdown_offset = data
        .breakdown_offset
        .min(total.saturating_sub(layout.breakdown_visible()));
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

unsafe fn mouse_hit(window: HWND, lparam: LPARAM) -> Option<Hit> {
    let (layout, _, _, dpi) = client_layout(window)?;
    let x = lparam as i16 as f32 * 96.0 / dpi;
    let y = (lparam >> 16) as i16 as f32 * 96.0 / dpi;
    DASHBOARD.with(|dashboard| {
        dashboard
            .borrow()
            .as_ref()
            .and_then(|dashboard| layout.hit(&dashboard.data, x, y))
    })
}

fn activate(hit: Hit) {
    let (changed, force) = DASHBOARD.with(|dashboard| {
        let mut dashboard = dashboard.borrow_mut();
        let Some(dashboard) = dashboard.as_mut() else {
            return (false, false);
        };
        let data = &mut dashboard.data;
        let today = Local::now().date_naive();
        match hit {
            Hit::Period(period) => data.selection.select_period(period, today),
            Hit::Previous => data.selection.navigate(-1, today),
            Hit::Next => data.selection.navigate(1, today),
            Hit::Today => data.selection.anchor = today,
            Hit::Filter(filter) => data.filter = filter,
            Hit::Day(index) => {
                let Some(day) = data
                    .report
                    .as_ref()
                    .and_then(|report| report.heatmap.days.get(index))
                else {
                    return (false, false);
                };
                data.selection.select_day(day.date);
            }
            Hit::Retry => return (true, true),
            Hit::Bucket(_) => return (false, false),
        }
        data.breakdown_offset = 0;
        (true, false)
    });
    if changed {
        reload(force);
    }
}

unsafe fn scroll(window: HWND, wparam: WPARAM, lparam: LPARAM) {
    let Some((layout, _, _, dpi)) = client_layout(window) else {
        return;
    };
    let mut point = POINT {
        x: lparam as i16 as i32,
        y: (lparam >> 16) as i16 as i32,
    };
    if ScreenToClient(window, &mut point) == 0 {
        return;
    }
    let x = point.x as f32 * 96.0 / dpi;
    let y = point.y as f32 * 96.0 / dpi;
    let delta = (wparam >> 16) as i16;
    let movement = if delta < 0 { 3 } else { -3 };
    let changed = DASHBOARD.with(|dashboard| {
        let mut dashboard = dashboard.borrow_mut();
        let Some(dashboard) = dashboard.as_mut() else {
            return false;
        };
        let data = &mut dashboard.data;
        let before = (data.sidebar_offset, data.breakdown_offset);
        if layout.in_sidebar(x, y) {
            data.sidebar_offset = data.sidebar_offset.saturating_add_signed(movement);
        } else if layout.in_breakdown(x, y) {
            data.breakdown_offset = data.breakdown_offset.saturating_add_signed(movement);
        } else {
            return false;
        }
        clamp_scroll(layout, data);
        let changed = before != (data.sidebar_offset, data.breakdown_offset);
        if changed {
            data.hover = None;
        }
        changed
    });
    if changed {
        InvalidateRect(window, null(), 0);
    }
}

unsafe fn paint(window: HWND) {
    let mut paint: PAINTSTRUCT = zeroed();
    let dc = BeginPaint(window, &mut paint);
    let success = if let Some((layout, width, height, dpi)) = client_layout(window) {
        DASHBOARD.with(|dashboard| {
            let mut dashboard = dashboard.borrow_mut();
            let Some(dashboard) = dashboard.as_mut() else {
                return true;
            };
            for _ in 0..2 {
                if dashboard.renderer.is_none() {
                    dashboard.renderer = CrystalRenderer::new(
                        windows::Win32::Foundation::HWND(window),
                        width,
                        height,
                        dpi,
                    )
                    .ok();
                }
                if let Some(renderer) = &dashboard.renderer {
                    if renderer
                        .resize(width, height, dpi)
                        .and_then(|_| renderer.draw(layout, &dashboard.data))
                        .is_ok()
                    {
                        return true;
                    }
                }
                dashboard.renderer = None;
            }
            false
        })
    } else {
        true
    };
    if !success && !dc.is_null() {
        let brush = CreateSolidBrush(0x2b1b21);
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
            wide(tr("Luma could not initialize Crystal graphics.")).as_ptr(),
            -1,
            &mut bounds,
            DT_CENTER | DT_VCENTER | DT_SINGLELINE,
        );
    }
    EndPaint(window, &paint);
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
        WM_GETMINMAXINFO => {
            let dpi = GetDpiForWindow(window).max(96);
            let mut bounds = RECT {
                left: 0,
                top: 0,
                right: (820 * dpi / 96) as i32,
                bottom: (560 * dpi / 96) as i32,
            };
            AdjustWindowRectExForDpi(&mut bounds, STYLE, 0, 0, dpi);
            let info = &mut *(lparam as *mut MINMAXINFO);
            info.ptMinTrackSize.x = bounds.right - bounds.left;
            info.ptMinTrackSize.y = bounds.bottom - bounds.top;
            0
        }
        WM_SIZE => {
            if wparam == SIZE_MINIMIZED as usize {
                DASHBOARD.with(|dashboard| {
                    if let Some(dashboard) = dashboard.borrow_mut().as_mut() {
                        dashboard.renderer = None;
                        dashboard.cached_segments = Vec::new();
                        dashboard.loaded_range = None;
                        dashboard.data.report = None;
                        dashboard.revision = None;
                    }
                });
            } else {
                if let Some((layout, _, _, _)) = client_layout(window) {
                    DASHBOARD.with(|dashboard| {
                        if let Some(dashboard) = dashboard.borrow_mut().as_mut() {
                            clamp_scroll(layout, &mut dashboard.data);
                            dashboard.data.hover = None;
                        }
                    });
                }
                refresh(tray::analytics_revision());
                InvalidateRect(window, null(), 0);
            }
            0
        }
        WM_DPICHANGED => {
            let bounds = &*(lparam as *const RECT);
            SetWindowPos(
                window,
                null_mut(),
                bounds.left,
                bounds.top,
                bounds.right - bounds.left,
                bounds.bottom - bounds.top,
                SWP_NOZORDER | SWP_NOACTIVATE,
            );
            InvalidateRect(window, null(), 0);
            0
        }
        WM_ACTIVATE if wparam & 0xffff != WA_INACTIVE as usize => {
            refresh(tray::analytics_revision());
            DefWindowProcW(window, message, wparam, lparam)
        }
        WM_TIMECHANGE => {
            if IsWindowVisible(window) != 0 && IsIconic(window) == 0 {
                reload(true);
            } else {
                DASHBOARD.with(|dashboard| {
                    if let Some(dashboard) = dashboard.borrow_mut().as_mut() {
                        dashboard.revision = None;
                    }
                });
            }
            0
        }
        WM_MOUSEMOVE => {
            let hit = mouse_hit(window, lparam);
            let (changed, track) = DASHBOARD.with(|dashboard| {
                let mut dashboard = dashboard.borrow_mut();
                let Some(dashboard) = dashboard.as_mut() else {
                    return (false, false);
                };
                let changed = dashboard.data.hover != hit;
                dashboard.data.hover = hit;
                (changed, !dashboard.tracking_mouse)
            });
            if track {
                let mut info = TRACKMOUSEEVENT {
                    cbSize: size_of::<TRACKMOUSEEVENT>() as u32,
                    dwFlags: TME_LEAVE,
                    hwndTrack: window,
                    dwHoverTime: 0,
                };
                let tracking = TrackMouseEvent(&mut info) != 0;
                DASHBOARD.with(|dashboard| {
                    if let Some(dashboard) = dashboard.borrow_mut().as_mut() {
                        dashboard.tracking_mouse = tracking;
                    }
                });
            }
            if changed {
                InvalidateRect(window, null(), 0);
            }
            0
        }
        WM_MOUSELEAVE => {
            DASHBOARD.with(|dashboard| {
                if let Some(dashboard) = dashboard.borrow_mut().as_mut() {
                    dashboard.tracking_mouse = false;
                    dashboard.data.hover = None;
                }
            });
            InvalidateRect(window, null(), 0);
            0
        }
        WM_LBUTTONUP => {
            if let Some(hit) = mouse_hit(window, lparam) {
                activate(hit);
            }
            0
        }
        WM_MOUSEWHEEL => {
            scroll(window, wparam, lparam);
            0
        }
        WM_KEYDOWN => {
            if ui::global_modifier_pressed() {
                return DefWindowProcW(window, message, wparam, lparam);
            }
            let hit = match wparam as u16 {
                VK_LEFT => Some(Hit::Previous),
                VK_RIGHT => Some(Hit::Next),
                VK_HOME => Some(Hit::Today),
                VK_F5 => Some(Hit::Retry),
                0x44 => Some(Hit::Period(Period::Day)),
                0x57 => Some(Hit::Period(Period::Week)),
                0x4d => Some(Hit::Period(Period::Month)),
                0x59 => Some(Hit::Period(Period::Year)),
                _ => None,
            };
            if let Some(hit) = hit {
                activate(hit);
                0
            } else {
                DefWindowProcW(window, message, wparam, lparam)
            }
        }
        WM_DESTROY => {
            DASHBOARD.with(|dashboard| *dashboard.borrow_mut() = None);
            0
        }
        _ => DefWindowProcW(window, message, wparam, lparam),
    }
}

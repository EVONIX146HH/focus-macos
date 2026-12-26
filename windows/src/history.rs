use crate::tray::{self, wide};
use crate::ui::{self, colorref, duration_text, tr};
use luma_windows::sessions::SessionStatus;
use std::cell::{Cell, RefCell};
use std::io;
use std::mem::{size_of, zeroed};
use std::ptr::{null, null_mut};
use windows::Win32::Graphics::Dwm::{
    DwmSetWindowAttribute, DWMWA_CAPTION_COLOR, DWMWA_TEXT_COLOR, DWMWA_USE_IMMERSIVE_DARK_MODE,
};
use windows_sys::Win32::Foundation::{FILETIME, HWND, LPARAM, LRESULT, RECT, SYSTEMTIME, WPARAM};
use windows_sys::Win32::Graphics::Gdi::{
    CreateSolidBrush, DeleteObject, FillRect, GetStockObject, GetSysColorBrush, InvalidateRect,
    SetBkColor, SetTextColor, COLOR_WINDOW, DEFAULT_GUI_FONT, HBRUSH, HDC,
};
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::System::Time::{FileTimeToSystemTime, SystemTimeToTzSpecificLocalTimeEx};
use windows_sys::Win32::UI::Controls::*;
use windows_sys::Win32::UI::HiDpi::{AdjustWindowRectExForDpi, GetDpiForSystem, GetDpiForWindow};
use windows_sys::Win32::UI::WindowsAndMessaging::*;

const MORE: usize = 1;
const STYLE: u32 = WS_OVERLAPPEDWINDOW;
const PAGE_SIZE: usize = 100;

struct HistoryWindow {
    window: HWND,
    list: HWND,
    summary: HWND,
    more: HWND,
    limit: usize,
    revision: Option<u64>,
    colors: Vec<Option<u32>>,
    background: HBRUSH,
}

thread_local! {
    static HISTORY: RefCell<Option<HistoryWindow>> = const { RefCell::new(None) };
    static REGISTERED: Cell<bool> = const { Cell::new(false) };
}

fn date_text(unix_seconds: f64) -> String {
    if !unix_seconds.is_finite() || unix_seconds < -11_644_473_600.0 {
        return String::from("—");
    }
    let ticks = ((unix_seconds + 11_644_473_600.0) * 10_000_000.0) as u64;
    let file_time = FILETIME {
        dwLowDateTime: ticks as u32,
        dwHighDateTime: (ticks >> 32) as u32,
    };
    unsafe {
        let mut utc: SYSTEMTIME = zeroed();
        let mut local: SYSTEMTIME = zeroed();
        if FileTimeToSystemTime(&file_time, &mut utc) == 0 {
            return String::from("—");
        }
        if SystemTimeToTzSpecificLocalTimeEx(null(), &utc, &mut local) == 0 {
            local = utc;
        }
        format!(
            "{:04}-{:02}-{:02} {:02}:{:02}",
            local.wYear, local.wMonth, local.wDay, local.wHour, local.wMinute
        )
    }
}

pub fn show() -> io::Result<()> {
    unsafe {
        let existing =
            HISTORY.with(|history| history.borrow().as_ref().map(|history| history.window));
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
            refresh(tray::history_revision());
            return Ok(());
        }
        let class_name = wide("LumaHistoryWindow");
        let instance = GetModuleHandleW(null());
        if !REGISTERED.with(Cell::get) {
            let controls = INITCOMMONCONTROLSEX {
                dwSize: size_of::<INITCOMMONCONTROLSEX>() as u32,
                dwICC: ICC_LISTVIEW_CLASSES,
            };
            if InitCommonControlsEx(&controls) == 0 {
                return Err(io::Error::other("Could not initialize history controls"));
            }
            let class = WNDCLASSW {
                lpfnWndProc: Some(history_proc),
                hInstance: instance,
                hCursor: LoadCursorW(null_mut(), IDC_ARROW),
                hIcon: crate::system::application_icon(),
                hbrBackground: GetSysColorBrush(COLOR_WINDOW),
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
            right: (650 * dpi / 96) as i32,
            bottom: (430 * dpi / 96) as i32,
        };
        if AdjustWindowRectExForDpi(&mut frame, STYLE, 0, 0, dpi) == 0 {
            return Err(io::Error::last_os_error());
        }
        let window = CreateWindowExW(
            0,
            class_name.as_ptr(),
            wide(tr("Luma — History")).as_ptr(),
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
        let native_window = windows::Win32::Foundation::HWND(window);
        let palette = ui::palette();
        let dark = i32::from(palette.dark);
        let caption = colorref(ui::palette().surface);
        let ink = colorref(ui::palette().ink);
        let _ = DwmSetWindowAttribute(
            native_window,
            DWMWA_USE_IMMERSIVE_DARK_MODE,
            (&dark as *const i32).cast(),
            4,
        );
        let _ = DwmSetWindowAttribute(
            native_window,
            DWMWA_CAPTION_COLOR,
            (&caption as *const u32).cast(),
            4,
        );
        let _ = DwmSetWindowAttribute(
            native_window,
            DWMWA_TEXT_COLOR,
            (&ink as *const u32).cast(),
            4,
        );
        let summary = CreateWindowExW(
            0,
            wide("STATIC").as_ptr(),
            wide(tr("Focus history")).as_ptr(),
            WS_CHILD | WS_VISIBLE,
            0,
            0,
            0,
            0,
            window,
            null_mut(),
            instance,
            null(),
        );
        let list = CreateWindowExW(
            WS_EX_CLIENTEDGE,
            WC_LISTVIEWW,
            null(),
            WS_CHILD
                | WS_VISIBLE
                | WS_TABSTOP
                | LVS_REPORT
                | LVS_SINGLESEL
                | LVS_SHOWSELALWAYS
                | LVS_NOSORTHEADER,
            0,
            0,
            0,
            0,
            window,
            null_mut(),
            instance,
            null(),
        );
        let more = CreateWindowExW(
            0,
            wide("BUTTON").as_ptr(),
            wide(tr("Load more")).as_ptr(),
            WS_CHILD | WS_TABSTOP | BS_PUSHBUTTON as u32,
            0,
            0,
            0,
            0,
            window,
            MORE as HMENU,
            instance,
            null(),
        );
        if summary.is_null() || list.is_null() || more.is_null() {
            DestroyWindow(window);
            return Err(io::Error::last_os_error());
        }
        for control in [summary, list, more] {
            SendMessageW(
                control,
                WM_SETFONT,
                GetStockObject(DEFAULT_GUI_FONT) as WPARAM,
                1,
            );
        }
        SendMessageW(
            list,
            LVM_SETEXTENDEDLISTVIEWSTYLE,
            0,
            (LVS_EX_FULLROWSELECT | LVS_EX_DOUBLEBUFFER) as LPARAM,
        );
        SendMessageW(
            list,
            LVM_SETBKCOLOR,
            0,
            colorref(ui::palette().background) as LPARAM,
        );
        SendMessageW(
            list,
            LVM_SETTEXTBKCOLOR,
            0,
            colorref(ui::palette().background) as LPARAM,
        );
        SendMessageW(
            list,
            LVM_SETTEXTCOLOR,
            0,
            colorref(ui::palette().ink) as LPARAM,
        );
        for (index, (heading, width)) in [
            (tr("Project"), 185),
            (tr("Started"), 165),
            (tr("Focus time"), 125),
            (tr("Status"), 135),
        ]
        .into_iter()
        .enumerate()
        {
            let mut title = wide(heading);
            let column = LVCOLUMNW {
                mask: LVCF_TEXT | LVCF_WIDTH | LVCF_SUBITEM,
                cx: width * dpi as i32 / 96,
                pszText: title.as_mut_ptr(),
                iSubItem: index as i32,
                ..zeroed()
            };
            SendMessageW(
                list,
                LVM_INSERTCOLUMNW,
                index,
                &column as *const LVCOLUMNW as LPARAM,
            );
        }
        let background = CreateSolidBrush(colorref(ui::palette().background));
        if background.is_null() {
            DestroyWindow(window);
            return Err(io::Error::last_os_error());
        }
        HISTORY.with(|history| {
            *history.borrow_mut() = Some(HistoryWindow {
                window,
                list,
                summary,
                more,
                limit: PAGE_SIZE,
                revision: None,
                colors: Vec::new(),
                background,
            })
        });
        layout(window);
        reload();
        ShowWindow(window, SW_SHOW);
        SetForegroundWindow(window);
        Ok(())
    }
}

unsafe fn layout(window: HWND) {
    let controls = HISTORY.with(|history| {
        history
            .borrow()
            .as_ref()
            .map(|history| (history.list, history.summary, history.more))
    });
    let Some((list, summary, more)) = controls else {
        return;
    };
    let mut bounds: RECT = zeroed();
    GetClientRect(window, &mut bounds);
    let scale = GetDpiForWindow(window).max(96) as i32;
    let margin = 14 * scale / 96;
    let header = 28 * scale / 96;
    let footer = 36 * scale / 96;
    let width = (bounds.right - margin * 2).max(1);
    let height = (bounds.bottom - margin * 2 - header - footer).max(1);
    MoveWindow(summary, margin, margin, width, header, 1);
    MoveWindow(list, margin, margin + header, width, height, 1);
    MoveWindow(
        more,
        (bounds.right - 120 * scale / 96 - margin).max(margin),
        margin + header + height + 5 * scale / 96,
        120 * scale / 96,
        27 * scale / 96,
        1,
    );
    let columns = [0.30, 0.27, 0.20, 0.23];
    for (index, share) in columns.into_iter().enumerate() {
        SendMessageW(
            list,
            LVM_SETCOLUMNWIDTH,
            index,
            ((width - 22 * scale / 96).max(1) as f32 * share) as LPARAM,
        );
    }
}

unsafe fn item(list: HWND, row: i32, column: i32, text: &str) {
    let mut units = wide(text);
    let mut item = LVITEMW {
        mask: LVIF_TEXT,
        iItem: row,
        iSubItem: column,
        pszText: units.as_mut_ptr(),
        ..zeroed()
    };
    if column == 0 {
        SendMessageW(
            list,
            LVM_INSERTITEMW,
            0,
            &mut item as *mut LVITEMW as LPARAM,
        );
    } else {
        SendMessageW(
            list,
            LVM_SETITEMTEXTW,
            row as WPARAM,
            &mut item as *mut LVITEMW as LPARAM,
        );
    }
}

fn reload() {
    let controls = HISTORY.with(|history| {
        history
            .borrow()
            .as_ref()
            .map(|history| (history.list, history.summary, history.more, history.limit))
    });
    let Some((list, summary, more, limit)) = controls else {
        return;
    };
    let revision = tray::history_revision();
    match tray::history(limit.saturating_add(1)) {
        Ok(mut records) => unsafe {
            let has_more = records.len() > limit;
            records.truncate(limit);
            let colors = records
                .iter()
                .map(|record| record.project_color.map(|color| colorref(color.rgb())))
                .collect();
            HISTORY.with(|history| {
                if let Some(history) = history.borrow_mut().as_mut() {
                    history.colors = colors;
                    history.revision = Some(revision);
                }
            });
            SendMessageW(list, WM_SETREDRAW, 0, 0);
            SendMessageW(list, LVM_DELETEALLITEMS, 0, 0);
            for (index, record) in records.iter().enumerate() {
                let row = index as i32;
                item(
                    list,
                    row,
                    0,
                    record.project_name.as_deref().unwrap_or(tr("No project")),
                );
                item(list, row, 1, &date_text(record.session.started_at));
                item(list, row, 2, &duration_text(record.session.actual_duration));
                item(
                    list,
                    row,
                    3,
                    if record.session.status == SessionStatus::Completed {
                        tr("Completed")
                    } else {
                        tr("Ended early")
                    },
                );
            }
            SendMessageW(list, WM_SETREDRAW, 1, 0);
            InvalidateRect(list, null(), 1);
            let title = if records.is_empty() {
                tr("No recorded focus sessions yet.").to_owned()
            } else {
                if ui::russian() {
                    format!("Сохранено сессий: {}", records.len())
                } else {
                    format!("{} saved focus sessions", records.len())
                }
            };
            SetWindowTextW(summary, wide(&title).as_ptr());
            SetWindowTextW(more, wide(tr("Load more")).as_ptr());
            ShowWindow(more, if has_more { SW_SHOW } else { SW_HIDE });
        },
        Err(_) => unsafe {
            SetWindowTextW(summary, wide(tr("Could not load history.")).as_ptr());
            SetWindowTextW(more, wide(tr("Retry")).as_ptr());
            ShowWindow(more, SW_SHOW);
            HISTORY.with(|history| {
                if let Some(history) = history.borrow_mut().as_mut() {
                    history.revision = None;
                }
            });
        },
    }
}

pub fn refresh(revision: u64) {
    let changed = HISTORY.with(|history| {
        history
            .borrow()
            .as_ref()
            .is_some_and(|history| history.revision != Some(revision))
    });
    if changed {
        reload();
    }
}

pub fn appearance_changed() {
    let active = HISTORY.with(|history| {
        history
            .borrow()
            .as_ref()
            .map(|history| (history.window, history.list))
    });
    let Some((window, list)) = active else {
        return;
    };
    unsafe {
        let palette = ui::palette();
        let brush = CreateSolidBrush(colorref(palette.background));
        if !brush.is_null() {
            let old = HISTORY.with(|history| {
                std::mem::replace(
                    &mut history
                        .borrow_mut()
                        .as_mut()
                        .expect("history open")
                        .background,
                    brush,
                )
            });
            DeleteObject(old);
        }
        let hwnd = windows::Win32::Foundation::HWND(window);
        let dark = i32::from(palette.dark);
        let caption = colorref(palette.surface);
        let ink = colorref(palette.ink);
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
        SetWindowTextW(window, wide(tr("Luma — History")).as_ptr());
        SendMessageW(
            list,
            LVM_SETBKCOLOR,
            0,
            colorref(palette.background) as LPARAM,
        );
        SendMessageW(
            list,
            LVM_SETTEXTBKCOLOR,
            0,
            colorref(palette.background) as LPARAM,
        );
        SendMessageW(list, LVM_SETTEXTCOLOR, 0, ink as LPARAM);
        for (index, title) in ["Project", "Started", "Focus time", "Status"]
            .into_iter()
            .enumerate()
        {
            let mut title = wide(tr(title));
            let column = LVCOLUMNW {
                mask: LVCF_TEXT,
                pszText: title.as_mut_ptr(),
                ..zeroed()
            };
            SendMessageW(
                list,
                LVM_SETCOLUMNW,
                index,
                &column as *const LVCOLUMNW as LPARAM,
            );
        }
        InvalidateRect(window, null(), 1);
    }
    reload();
}

pub fn close() {
    let window = HISTORY.with(|history| history.borrow().as_ref().map(|history| history.window));
    if let Some(window) = window {
        unsafe {
            DestroyWindow(window);
        }
    }
}

unsafe extern "system" fn history_proc(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match message {
        WM_ERASEBKGND => {
            let brush =
                HISTORY.with(|history| history.borrow().as_ref().map(|history| history.background));
            if let Some(brush) = brush {
                let mut bounds: RECT = zeroed();
                GetClientRect(window, &mut bounds);
                FillRect(wparam as HDC, &bounds, brush);
                1
            } else {
                DefWindowProcW(window, message, wparam, lparam)
            }
        }
        WM_CTLCOLORSTATIC => {
            let brush =
                HISTORY.with(|history| history.borrow().as_ref().map(|history| history.background));
            if let Some(brush) = brush {
                SetTextColor(wparam as HDC, colorref(ui::palette().ink));
                SetBkColor(wparam as HDC, colorref(ui::palette().background));
                brush as LRESULT
            } else {
                DefWindowProcW(window, message, wparam, lparam)
            }
        }
        WM_SIZE => {
            layout(window);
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
            0
        }
        WM_COMMAND if wparam & 0xffff == MORE => {
            HISTORY.with(|history| {
                if let Some(history) = history.borrow_mut().as_mut() {
                    if history.revision.is_some() {
                        history.limit = history.limit.saturating_add(PAGE_SIZE);
                    }
                }
            });
            reload();
            0
        }
        WM_NOTIFY => {
            let header = &*(lparam as *const NMHDR);
            let is_list = HISTORY.with(|history| {
                history
                    .borrow()
                    .as_ref()
                    .is_some_and(|history| history.list == header.hwndFrom)
            });
            if !is_list || header.code != NM_CUSTOMDRAW as u32 {
                return DefWindowProcW(window, message, wparam, lparam);
            }
            let draw = &mut *(lparam as *mut NMLVCUSTOMDRAW);
            match draw.nmcd.dwDrawStage {
                CDDS_PREPAINT => CDRF_NOTIFYITEMDRAW as isize,
                CDDS_ITEMPREPAINT => CDRF_NOTIFYSUBITEMDRAW as isize,
                stage if stage == CDDS_ITEMPREPAINT | CDDS_SUBITEM => {
                    if draw.iSubItem == 0 && draw.nmcd.uItemState & CDIS_SELECTED == 0 {
                        if let Some(color) = HISTORY.with(|history| {
                            history
                                .borrow()
                                .as_ref()
                                .and_then(|history| history.colors.get(draw.nmcd.dwItemSpec))
                                .copied()
                                .flatten()
                        }) {
                            draw.clrText = color;
                        }
                    }
                    CDRF_DODEFAULT as isize
                }
                _ => CDRF_DODEFAULT as isize,
            }
        }
        WM_DESTROY => {
            let history = HISTORY.with(|history| history.borrow_mut().take());
            if let Some(history) = history {
                DeleteObject(history.background);
            }
            0
        }
        _ => DefWindowProcW(window, message, wparam, lparam),
    }
}

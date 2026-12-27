use crate::tray::{self, wide};
use crate::ui::{self, colorref, duration_text, tr};
use luma_windows::sessions::SessionStatus;
use std::cell::{Cell, RefCell};
use std::collections::VecDeque;
use std::io;
use std::mem::{size_of, zeroed};
use std::ptr::{null, null_mut};
use windows_sys::Win32::Foundation::{FILETIME, HWND, LPARAM, LRESULT, RECT, SYSTEMTIME, WPARAM};
use windows_sys::Win32::Graphics::Gdi::*;
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::System::SystemServices::SS_CENTER;
use windows_sys::Win32::System::Time::{FileTimeToSystemTime, SystemTimeToTzSpecificLocalTimeEx};
use windows_sys::Win32::UI::Controls::*;
use windows_sys::Win32::UI::HiDpi::GetDpiForWindow;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{ReleaseCapture, SetCapture, SetFocus};
use windows_sys::Win32::UI::Shell::{DefSubclassProc, RemoveWindowSubclass, SetWindowSubclass};
use windows_sys::Win32::UI::WindowsAndMessaging::*;

const MORE: usize = 1;
const LIST: usize = 2;
const PAGE_SIZE: usize = 100;
const MAX_ROW_CACHE_BYTES: usize = 8 * 1024 * 1024;

struct HistoryRow {
    text: [Vec<u16>; 4],
    project_color: Option<u32>,
    completed: bool,
}

#[derive(Clone, Copy, PartialEq, Eq)]
struct RowKey {
    index: usize,
    width: i32,
    height: i32,
    selected: bool,
}

#[derive(Default)]
struct RowCache {
    entries: VecDeque<(RowKey, HBITMAP)>,
    bytes: usize,
    dc: HDC,
    budget: usize,
}

impl RowCache {
    fn clear(&mut self) {
        for (_, bitmap) in self.entries.drain(..) {
            unsafe {
                DeleteObject(bitmap);
            }
        }
        self.bytes = 0;
        if !self.dc.is_null() {
            unsafe {
                DeleteDC(self.dc);
            }
            self.dc = null_mut();
        }
    }
}

impl Drop for RowCache {
    fn drop(&mut self) {
        self.clear();
    }
}

struct HistoryWindow {
    window: HWND,
    list: HWND,
    scrollbar: HWND,
    summary: HWND,
    empty: HWND,
    more: HWND,
    limit: usize,
    revision: Option<u64>,
    records: Vec<HistoryRow>,
    columns: [i32; 4],
    layout_size: Option<(i32, i32, i32)>,
    row_cache: RowCache,
    background: HBRUSH,
    font: HFONT,
    row_height: HIMAGELIST,
    dpi: u32,
}

thread_local! {
    static HISTORY: RefCell<Option<HistoryWindow>> = const { RefCell::new(None) };
    static REGISTERED: Cell<bool> = const { Cell::new(false) };
    static SCROLL_DRAG: Cell<Option<i32>> = const { Cell::new(None) };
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

pub fn create(parent: HWND, bounds: RECT) -> io::Result<HWND> {
    unsafe {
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
                hbrBackground: null_mut(),
                lpszClassName: class_name.as_ptr(),
                ..zeroed()
            };
            if RegisterClassW(&class) == 0 {
                return Err(io::Error::last_os_error());
            }
            let scrollbar_class = wide("LumaHistoryScrollbar");
            let scrollbar = WNDCLASSW {
                lpfnWndProc: Some(scrollbar_proc),
                hInstance: instance,
                hCursor: LoadCursorW(null_mut(), IDC_ARROW),
                lpszClassName: scrollbar_class.as_ptr(),
                ..zeroed()
            };
            if RegisterClassW(&scrollbar) == 0 {
                return Err(io::Error::last_os_error());
            }
            REGISTERED.with(|registered| registered.set(true));
        }
        let dpi = GetDpiForWindow(parent).max(96);
        let window = CreateWindowExW(
            WS_EX_CONTROLPARENT,
            class_name.as_ptr(),
            wide("Luma — History").as_ptr(),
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
        let empty = CreateWindowExW(
            0,
            wide("STATIC").as_ptr(),
            wide(tr("No recorded focus sessions yet.")).as_ptr(),
            WS_CHILD | SS_CENTER as u32,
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
            0,
            WC_LISTVIEWW,
            wide(tr("Focus history")).as_ptr(),
            WS_CHILD
                | WS_VISIBLE
                | WS_CLIPSIBLINGS
                | WS_TABSTOP
                | LVS_REPORT
                | LVS_NOCOLUMNHEADER
                | LVS_OWNERDRAWFIXED
                | LVS_SINGLESEL
                | LVS_SHAREIMAGELISTS
                | LVS_SHOWSELALWAYS
                | LVS_NOSORTHEADER,
            0,
            0,
            0,
            0,
            window,
            LIST as HMENU,
            instance,
            null(),
        );
        let more = CreateWindowExW(
            0,
            wide("BUTTON").as_ptr(),
            wide(tr("Load more")).as_ptr(),
            WS_CHILD | WS_TABSTOP | BS_OWNERDRAW as u32,
            0,
            0,
            0,
            0,
            window,
            MORE as HMENU,
            instance,
            null(),
        );
        let scrollbar = CreateWindowExW(
            0,
            wide("LumaHistoryScrollbar").as_ptr(),
            null(),
            WS_CHILD | WS_CLIPSIBLINGS,
            0,
            0,
            0,
            0,
            window,
            null_mut(),
            instance,
            list.cast(),
        );
        if summary.is_null()
            || empty.is_null()
            || list.is_null()
            || more.is_null()
            || scrollbar.is_null()
        {
            DestroyWindow(window);
            return Err(io::Error::last_os_error());
        }
        ui::prepare_button(more);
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
                scrollbar,
                summary,
                empty,
                more,
                limit: PAGE_SIZE,
                revision: None,
                records: Vec::new(),
                columns: [0; 4],
                layout_size: None,
                row_cache: RowCache::default(),
                background,
                font: null_mut(),
                row_height: 0,
                dpi: 0,
            })
        });
        if SetWindowSubclass(list, Some(list_scroll_proc), 1, scrollbar as usize) == 0 {
            DestroyWindow(window);
            return Err(io::Error::last_os_error());
        }
        update_metrics(window);
        layout(window);
        reload();
        Ok(window)
    }
}

/// Keep the native list and its accessibility/keyboard scrolling, covering only
/// its non-client scroll bar with a palette-aware draggable thumb.
unsafe fn sync_scrollbar() {
    let controls = HISTORY.with(|history| {
        history
            .borrow()
            .as_ref()
            .map(|state| (state.window, state.list, state.scrollbar))
    });
    let Some((parent, list, scrollbar)) = controls else {
        return;
    };
    let count = SendMessageW(list, LVM_GETITEMCOUNT, 0, 0) as i32;
    let page = (SendMessageW(list, LVM_GETCOUNTPERPAGE, 0, 0) as i32).max(1);
    let mut outer: RECT = zeroed();
    let mut client: RECT = zeroed();
    GetWindowRect(list, &mut outer);
    GetClientRect(list, &mut client);
    let width = outer.right - outer.left - client.right;
    if count <= page || width <= 0 || GetWindowLongPtrW(list, GWL_STYLE) & WS_VISIBLE as isize == 0
    {
        ShowWindow(scrollbar, SW_HIDE);
        return;
    }
    let mut origin = windows_sys::Win32::Foundation::POINT {
        x: outer.right - width,
        y: outer.top,
    };
    ScreenToClient(parent, &mut origin);
    let mut existing: RECT = zeroed();
    GetWindowRect(scrollbar, &mut existing);
    if existing.left != outer.right - width
        || existing.top != outer.top
        || existing.right != outer.right
        || existing.bottom != outer.bottom
        || GetWindowLongPtrW(scrollbar, GWL_STYLE) & WS_VISIBLE as isize == 0
    {
        SetWindowPos(
            scrollbar,
            HWND_TOP,
            origin.x,
            origin.y,
            width,
            outer.bottom - outer.top,
            SWP_NOACTIVATE | SWP_SHOWWINDOW,
        );
    }
    InvalidateRect(scrollbar, null(), 0);
}

struct ScrollThumb {
    bounds: RECT,
    track_top: i32,
    travel: i32,
    max_top: i32,
}

unsafe fn scroll_thumb(scrollbar: HWND, list: HWND) -> Option<ScrollThumb> {
    let count = SendMessageW(list, LVM_GETITEMCOUNT, 0, 0) as i32;
    let page = (SendMessageW(list, LVM_GETCOUNTPERPAGE, 0, 0) as i32).max(1);
    let max_top = count - page;
    let mut bounds: RECT = zeroed();
    GetClientRect(scrollbar, &mut bounds);
    let dpi = GetDpiForWindow(scrollbar).max(96) as i32;
    let margin = (3 * dpi / 96).max(2);
    let track = bounds.bottom - margin * 2;
    if max_top <= 0 || track <= 0 {
        return None;
    }
    let height = (track * page / count).max(24 * dpi / 96).min(track);
    let travel = track - height;
    let top = (SendMessageW(list, LVM_GETTOPINDEX, 0, 0) as i32).clamp(0, max_top);
    let y = margin + (i64::from(travel) * i64::from(top) / i64::from(max_top)) as i32;
    Some(ScrollThumb {
        bounds: RECT {
            left: margin,
            top: y,
            right: bounds.right - margin,
            bottom: y + height,
        },
        track_top: margin,
        travel,
        max_top,
    })
}

unsafe fn scroll_to(scrollbar: HWND, list: HWND, y: i32, offset: i32) {
    let Some(thumb) = scroll_thumb(scrollbar, list) else {
        return;
    };
    if thumb.travel <= 0 {
        return;
    }
    let position = (y - offset - thumb.track_top).clamp(0, thumb.travel);
    let target = ((i64::from(position) * i64::from(thumb.max_top) + i64::from(thumb.travel / 2))
        / i64::from(thumb.travel)) as i32;
    let top = SendMessageW(list, LVM_GETTOPINDEX, 0, 0) as i32;
    if target == top {
        return;
    }
    let mut row = RECT {
        left: LVIR_BOUNDS as i32,
        ..zeroed()
    };
    if SendMessageW(
        list,
        LVM_GETITEMRECT,
        top as WPARAM,
        &mut row as *mut RECT as LPARAM,
    ) != 0
    {
        let height = (row.bottom - row.top).max(1);
        SendMessageW(
            list,
            LVM_SCROLL,
            0,
            (target - top).saturating_mul(height) as LPARAM,
        );
    }
}

unsafe extern "system" fn list_scroll_proc(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
    id: usize,
    reference: usize,
) -> LRESULT {
    if message == WM_NCDESTROY {
        RemoveWindowSubclass(window, Some(list_scroll_proc), id);
    }
    let scroll_input = matches!(
        message,
        WM_VSCROLL | WM_MOUSEWHEEL | WM_KEYDOWN | WM_LBUTTONDOWN | LVM_SCROLL | LVM_ENSUREVISIBLE
    );
    let previous_top = if scroll_input {
        SendMessageW(window, LVM_GETTOPINDEX, 0, 0)
    } else {
        0
    };
    let result = DefSubclassProc(window, message, wparam, lparam);
    if scroll_input && SendMessageW(window, LVM_GETTOPINDEX, 0, 0) != previous_top {
        InvalidateRect(reference as HWND, null(), 0);
    }
    result
}

unsafe extern "system" fn scrollbar_proc(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    if message == WM_NCCREATE {
        let create = &*(lparam as *const CREATESTRUCTW);
        SetWindowLongPtrW(window, GWLP_USERDATA, create.lpCreateParams as isize);
        return DefWindowProcW(window, message, wparam, lparam);
    }
    let list = GetWindowLongPtrW(window, GWLP_USERDATA) as HWND;
    match message {
        WM_ERASEBKGND => 1,
        WM_PAINT => {
            let mut paint: PAINTSTRUCT = zeroed();
            let dc = BeginPaint(window, &mut paint);
            let palette = ui::palette();
            let mut bounds: RECT = zeroed();
            GetClientRect(window, &mut bounds);
            let background = CreateSolidBrush(colorref(palette.background));
            FillRect(dc, &bounds, background);
            DeleteObject(background);
            if let Some(thumb) = scroll_thumb(window, list) {
                let diameter = (thumb.bounds.right - thumb.bounds.left).max(1);
                let track = RECT {
                    left: thumb.bounds.left,
                    top: thumb.track_top,
                    right: thumb.bounds.right,
                    bottom: bounds.bottom - thumb.track_top,
                };
                ui::rounded_box(dc, track, palette.surface, palette.surface, diameter);
                let color = if SCROLL_DRAG.with(Cell::get).is_some() {
                    palette.focus
                } else {
                    palette.muted
                };
                ui::rounded_box(dc, thumb.bounds, color, color, diameter);
            }
            EndPaint(window, &paint);
            0
        }
        WM_LBUTTONDOWN => {
            if let Some(thumb) = scroll_thumb(window, list) {
                let y = (lparam >> 16) as i16 as i32;
                let offset = if (thumb.bounds.top..thumb.bounds.bottom).contains(&y) {
                    y - thumb.bounds.top
                } else {
                    (thumb.bounds.bottom - thumb.bounds.top) / 2
                };
                SCROLL_DRAG.with(|drag| drag.set(Some(offset)));
                SetFocus(list);
                SetCapture(window);
                scroll_to(window, list, y, offset);
                InvalidateRect(window, null(), 0);
            }
            0
        }
        WM_MOUSEMOVE => {
            if let Some(offset) = SCROLL_DRAG.with(Cell::get) {
                scroll_to(window, list, (lparam >> 16) as i16 as i32, offset);
            }
            0
        }
        WM_LBUTTONUP => {
            ReleaseCapture();
            0
        }
        WM_CAPTURECHANGED => {
            if SCROLL_DRAG.with(|drag| drag.replace(None)).is_some() {
                InvalidateRect(window, null(), 0);
            }
            0
        }
        WM_DESTROY => {
            SCROLL_DRAG.with(|drag| drag.set(None));
            0
        }
        WM_MOUSEWHEEL => SendMessageW(list, message, wparam, lparam),
        _ => DefWindowProcW(window, message, wparam, lparam),
    }
}

unsafe fn update_metrics(window: HWND) {
    let dpi = GetDpiForWindow(window).max(96);
    let existing = HISTORY.with(|history| {
        history.borrow().as_ref().map(|state| {
            (
                state.list,
                state.summary,
                state.empty,
                state.more,
                state.dpi,
            )
        })
    });
    let Some((list, summary, empty, more, old_dpi)) = existing else {
        return;
    };
    if dpi == old_dpi {
        return;
    }
    let font = CreateFontW(
        -14 * dpi as i32 / 96,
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
    let rows = ImageList_Create(1, 38 * dpi as i32 / 96, ILC_COLOR32, 1, 0);
    if font.is_null() || rows == 0 {
        if !font.is_null() {
            DeleteObject(font);
        }
        if rows != 0 {
            ImageList_Destroy(rows);
        }
        return;
    }
    let (old_font, old_rows) = HISTORY.with(|history| {
        let mut history = history.borrow_mut();
        let state = history.as_mut().expect("history open");
        state.dpi = dpi;
        state.row_cache.clear();
        (
            std::mem::replace(&mut state.font, font),
            std::mem::replace(&mut state.row_height, rows),
        )
    });
    for control in [
        list,
        summary,
        empty,
        more,
        SendMessageW(list, LVM_GETHEADER, 0, 0) as HWND,
    ] {
        SendMessageW(control, WM_SETFONT, font as WPARAM, 1);
    }
    SendMessageW(
        list,
        LVM_SETIMAGELIST,
        LVSIL_SMALL as WPARAM,
        rows as LPARAM,
    );
    if !old_font.is_null() {
        DeleteObject(old_font);
    }
    if old_rows != 0 {
        ImageList_Destroy(old_rows);
    }
}

unsafe fn layout(window: HWND) {
    let mut bounds: RECT = zeroed();
    GetClientRect(window, &mut bounds);
    let scale = GetDpiForWindow(window).max(96) as i32;
    let size = (bounds.right, bounds.bottom, scale);
    let controls = HISTORY.with(|history| {
        let mut history = history.borrow_mut();
        let state = history.as_mut()?;
        if state.layout_size == Some(size) {
            return None;
        }
        state.layout_size = Some(size);
        Some((state.list, state.summary, state.empty, state.more))
    });
    let Some((list, summary, empty, more)) = controls else {
        return;
    };
    let margin = 24 * scale / 96;
    let header = 36 * scale / 96;
    let footer = 36 * scale / 96;
    let width = (bounds.right - margin * 2).max(1);
    let columns_header = 34 * scale / 96;
    let height = (bounds.bottom - margin * 2 - header - columns_header - footer).max(1);
    let viewport_bytes = (width as usize)
        .saturating_mul((height + 76 * scale / 96) as usize)
        .saturating_mul(4);
    let budget = if viewport_bytes <= MAX_ROW_CACHE_BYTES {
        viewport_bytes
    } else {
        0
    };
    HISTORY.with(|history| {
        let mut history = history.borrow_mut();
        let cache = &mut history.as_mut().expect("history open").row_cache;
        if cache.budget != budget {
            cache.clear();
            cache.budget = budget;
        }
    });
    MoveWindow(summary, margin, margin, width, header, 0);
    MoveWindow(
        empty,
        margin,
        (bounds.bottom - 60 * scale / 96) / 2,
        width,
        60 * scale / 96,
        0,
    );
    MoveWindow(
        list,
        margin,
        margin + header + columns_header,
        width,
        height,
        0,
    );
    MoveWindow(
        more,
        (bounds.right - 120 * scale / 96 - margin).max(margin),
        margin + header + columns_header + height + 5 * scale / 96,
        120 * scale / 96,
        27 * scale / 96,
        0,
    );
    let columns = [0.30, 0.27, 0.20, 0.23]
        .map(|share| ((width - 22 * scale / 96).max(1) as f32 * share) as i32);
    let old_columns = HISTORY.with(|history| {
        let mut history = history.borrow_mut();
        let state = history.as_mut().expect("history open");
        if state.columns != columns {
            state.row_cache.clear();
        }
        std::mem::replace(&mut state.columns, columns)
    });
    for (index, column_width) in columns.into_iter().enumerate() {
        if column_width == old_columns[index] {
            continue;
        }
        SendMessageW(list, LVM_SETCOLUMNWIDTH, index, column_width as LPARAM);
    }
    sync_scrollbar();
    RedrawWindow(
        window,
        null(),
        null_mut(),
        RDW_INVALIDATE | RDW_ALLCHILDREN | RDW_ERASE,
    );
}

unsafe fn item(list: HWND, row: i32, column: i32, text: &mut [u16]) {
    let mut item = LVITEMW {
        mask: LVIF_TEXT,
        iItem: row,
        iSubItem: column,
        pszText: text.as_mut_ptr(),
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
        history.borrow().as_ref().map(|history| {
            (
                history.list,
                history.summary,
                history.empty,
                history.more,
                history.limit,
            )
        })
    });
    let Some((list, summary, empty, more, limit)) = controls else {
        return;
    };
    let revision = tray::history_revision();
    match tray::history(limit.saturating_add(1)) {
        Ok(mut records) => unsafe {
            let has_more = records.len() > limit;
            records.truncate(limit);
            let mut rows: Vec<HistoryRow> = records
                .iter()
                .map(|record| {
                    let completed = record.session.status == SessionStatus::Completed;
                    HistoryRow {
                        text: [
                            wide(record.project_name.as_deref().unwrap_or(tr("No project"))),
                            wide(&date_text(record.session.started_at)),
                            wide(&duration_text(record.session.actual_duration)),
                            wide(tr(if completed {
                                "Completed"
                            } else {
                                "Ended early"
                            })),
                        ],
                        project_color: record.project_color.map(|color| color.rgb()),
                        completed,
                    }
                })
                .collect();
            SendMessageW(list, WM_SETREDRAW, 0, 0);
            SendMessageW(list, LVM_DELETEALLITEMS, 0, 0);
            for (index, row) in rows.iter_mut().enumerate() {
                for (column, text) in row.text.iter_mut().enumerate() {
                    item(list, index as i32, column as i32, text);
                }
            }
            HISTORY.with(|history| {
                if let Some(history) = history.borrow_mut().as_mut() {
                    history.records = rows;
                    history.row_cache.clear();
                    history.revision = Some(revision);
                }
            });
            SendMessageW(list, WM_SETREDRAW, 1, 0);
            warm_viewport(list);
            InvalidateRect(list, null(), 1);
            let title = if records.is_empty() {
                tr("Focus history").to_owned()
            } else {
                if ui::russian() {
                    format!("Сохранено сессий: {}", records.len())
                } else {
                    format!("{} saved focus sessions", records.len())
                }
            };
            SetWindowTextW(summary, wide(&title).as_ptr());
            SetWindowTextW(
                empty,
                wide(&format!(
                    "{}\r\n{}",
                    tr("No recorded focus sessions yet."),
                    tr("Finished focus sessions will appear here.")
                ))
                .as_ptr(),
            );
            ShowWindow(empty, if records.is_empty() { SW_SHOW } else { SW_HIDE });
            ShowWindow(list, if records.is_empty() { SW_HIDE } else { SW_SHOW });
            InvalidateRect(GetParent(list), null(), 1);
            SetWindowTextW(more, wide(tr("Load more")).as_ptr());
            ShowWindow(more, if has_more { SW_SHOW } else { SW_HIDE });
            sync_scrollbar();
        },
        Err(_) => unsafe {
            SetWindowTextW(summary, wide(tr("Focus history")).as_ptr());
            SetWindowTextW(empty, wide(tr("Could not load history.")).as_ptr());
            ShowWindow(empty, SW_SHOW);
            ShowWindow(list, SW_HIDE);
            InvalidateRect(GetParent(list), null(), 1);
            SetWindowTextW(more, wide(tr("Retry")).as_ptr());
            ShowWindow(more, SW_SHOW);
            sync_scrollbar();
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

pub(crate) fn verify_populated() -> io::Result<()> {
    let active = HISTORY.with(|history| {
        history
            .borrow()
            .as_ref()
            .map(|state| (state.list, state.empty, state.scrollbar))
    });
    let Some((list, empty, scrollbar)) = active else {
        return Err(io::Error::other("History window is missing"));
    };
    unsafe {
        if IsWindowVisible(list) == 0
            || IsWindowVisible(empty) != 0
            || SendMessageW(list, LVM_GETITEMCOUNT, 0, 0) < 1
            || GetWindowLongPtrW(list, GWL_STYLE) & LVS_NOCOLUMNHEADER as isize == 0
        {
            return Err(io::Error::other(
                "History list did not show the saved session with themed headings",
            ));
        }
        if IsWindowVisible(scrollbar) == 0 {
            return Err(io::Error::other("Themed history scroll bar is hidden"));
        }
        let thumb = scroll_thumb(scrollbar, list)
            .ok_or_else(|| io::Error::other("History scroll thumb is missing"))?;
        scroll_to(scrollbar, list, thumb.track_top + thumb.travel, 0);
        if SendMessageW(list, LVM_GETTOPINDEX, 0, 0) <= 0 {
            return Err(io::Error::other("Themed history scroll bar did not scroll"));
        }
        scroll_to(scrollbar, list, thumb.track_top, 0);
        if SendMessageW(list, LVM_GETTOPINDEX, 0, 0) != 0 {
            return Err(io::Error::other(
                "Themed history scroll bar did not return to top",
            ));
        }
        RedrawWindow(
            scrollbar,
            null(),
            null_mut(),
            RDW_INVALIDATE | RDW_UPDATENOW,
        );
        scroll_to(scrollbar, list, thumb.track_top, 0);
        if GetUpdateRect(scrollbar, null_mut(), 0) != 0 {
            return Err(io::Error::other(
                "Unchanged scroll position invalidated the thumb",
            ));
        }
        HISTORY.with(|history| {
            if let Some(state) = history.borrow_mut().as_mut() {
                state.row_cache.clear();
            }
        });
        warm_viewport(list);
        let visible = SendMessageW(list, LVM_GETCOUNTPERPAGE, 0, 0).max(0) as usize + 1;
        let cached = HISTORY.with(|history| {
            let history = history.borrow();
            let state = history.as_ref().expect("history open");
            let rows: Vec<_> = state
                .row_cache
                .entries
                .iter()
                .copied()
                .filter(|(key, _)| key.index < visible)
                .collect();
            (state.layout_size, rows, state.row_cache.budget)
        });
        if cached.2 > 0 && cached.1.is_empty() {
            return Err(io::Error::other(
                "History opened without preparing visible rows",
            ));
        }
        RedrawWindow(list, null(), null_mut(), RDW_INVALIDATE | RDW_UPDATENOW);
        let root = GetAncestor(list, GA_ROOT);
        let mut frame: RECT = zeroed();
        GetWindowRect(root, &mut frame);
        for offset in [8, 0] {
            SetWindowPos(
                root,
                null_mut(),
                frame.left + offset,
                frame.top,
                0,
                0,
                SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE,
            );
            RedrawWindow(list, null(), null_mut(), RDW_INVALIDATE | RDW_UPDATENOW);
        }
        let reused = HISTORY.with(|history| {
            let history = history.borrow();
            let state = history.as_ref().expect("history open");
            state.layout_size == cached.0
                && state.row_cache.entries.len() == cached.1.len()
                && cached.1.iter().all(|(key, bitmap)| {
                    state
                        .row_cache
                        .entries
                        .iter()
                        .any(|(current_key, current_bitmap)| {
                            current_key == key && current_bitmap == bitmap
                        })
                })
        });
        if !reused {
            return Err(io::Error::other(
                "Moving the history window rebuilt unchanged rows or layout",
            ));
        }
    }
    Ok(())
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
        update_metrics(window);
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
        let ink = colorref(palette.ink);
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

pub fn dpi_changed() {
    let active = HISTORY.with(|history| {
        history
            .borrow()
            .as_ref()
            .map(|state| (state.window, state.list))
    });
    if let Some((window, list)) = active {
        unsafe {
            update_metrics(window);
            layout(window);
            InvalidateRect(list, null(), 0);
            InvalidateRect(window, null(), 0);
        }
    }
}

unsafe fn paint_row(
    dc: HDC,
    bounds: RECT,
    row: &HistoryRow,
    columns: [i32; 4],
    font: HFONT,
    dpi: i32,
    key: RowKey,
) {
    let palette = ui::palette();
    let fill = if key.selected {
        palette.border
    } else if key.index % 2 == 0 {
        palette.surface
    } else {
        palette.background
    };
    let brush = CreateSolidBrush(colorref(fill));
    FillRect(dc, &bounds, brush);
    DeleteObject(brush);
    let old_font = SelectObject(dc, font);
    SetBkMode(dc, TRANSPARENT as i32);
    SetBkColor(dc, colorref(fill));
    let mut x = bounds.left;
    let padding = 8 * dpi / 96;
    for (column, (width, text)) in columns.into_iter().zip(&row.text).enumerate() {
        let mut cell = RECT {
            left: x + padding,
            top: bounds.top,
            right: x + width - padding,
            bottom: bounds.bottom,
        };
        if column == 0 {
            let diameter = 8 * dpi / 96;
            let top = (bounds.top + bounds.bottom - diameter) / 2;
            let dot = RECT {
                left: cell.left,
                top,
                right: cell.left + diameter,
                bottom: top + diameter,
            };
            let color = row.project_color.unwrap_or(palette.muted);
            ui::rounded_box(dc, dot, color, color, diameter);
            cell.left += diameter + padding;
        }
        let ink = match column {
            1 => palette.muted,
            3 if row.completed => palette.rest,
            3 => palette.muted,
            _ => palette.ink,
        };
        SetTextColor(dc, colorref(ink));
        DrawTextW(
            dc,
            text.as_ptr(),
            -1,
            &mut cell,
            DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS | DT_NOPREFIX,
        );
        x += width;
    }
    SelectObject(dc, old_font);
}

impl RowKey {
    fn bytes(self) -> usize {
        (self.width.max(0) as usize)
            .saturating_mul(self.height.max(0) as usize)
            .saturating_mul(4)
    }
}

impl RowCache {
    /// A window move can invalidate many visible rows. Reuse their fully painted
    /// surfaces rather than recreating GDI+ paths and measuring text on every frame.
    unsafe fn prepare(
        &mut self,
        source: HDC,
        key: RowKey,
        paint: &impl Fn(HDC, RECT),
    ) -> Option<HBITMAP> {
        let bytes = key.bytes();
        if bytes == 0 || bytes > self.budget {
            return None;
        }
        if self.dc.is_null() {
            self.dc = CreateCompatibleDC(source);
        }
        if self.dc.is_null() {
            return None;
        }
        if let Some(position) = self
            .entries
            .iter()
            .position(|(existing, _)| *existing == key)
        {
            let entry = self.entries.remove(position).expect("cached row");
            self.entries.push_back(entry);
            return Some(entry.1);
        }
        let bitmap = CreateCompatibleBitmap(source, key.width, key.height);
        if bitmap.is_null() {
            return None;
        }
        while self.bytes + bytes > self.budget {
            let Some((old_key, old_bitmap)) = self.entries.pop_front() else {
                break;
            };
            DeleteObject(old_bitmap);
            self.bytes -= old_key.bytes();
        }
        let previous = SelectObject(self.dc, bitmap);
        paint(
            self.dc,
            RECT {
                left: 0,
                top: 0,
                right: key.width,
                bottom: key.height,
            },
        );
        SelectObject(self.dc, previous);
        self.bytes += bytes;
        self.entries.push_back((key, bitmap));
        Some(bitmap)
    }

    unsafe fn draw(&mut self, draw: &DRAWITEMSTRUCT, key: RowKey, paint: impl Fn(HDC, RECT)) {
        let Some(bitmap) = self.prepare(draw.hDC, key, &paint) else {
            paint(draw.hDC, draw.rcItem);
            return;
        };
        let previous = SelectObject(self.dc, bitmap);
        BitBlt(
            draw.hDC,
            draw.rcItem.left,
            draw.rcItem.top,
            key.width,
            key.height,
            self.dc,
            0,
            0,
            SRCCOPY,
        );
        SelectObject(self.dc, previous);
    }
}

/// Prepare the initial viewport, including the partially visible final row,
/// before its parent is shown. A first window drag then reuses existing surfaces.
unsafe fn warm_viewport(list: HWND) {
    let active = HISTORY.with(|history| {
        history
            .borrow()
            .as_ref()
            .is_some_and(|state| state.row_cache.budget > 0 && !state.records.is_empty())
    });
    if !active {
        return;
    }
    let top = SendMessageW(list, LVM_GETTOPINDEX, 0, 0).max(0) as usize;
    let count = SendMessageW(list, LVM_GETITEMCOUNT, 0, 0).max(0) as usize;
    let page = SendMessageW(list, LVM_GETCOUNTPERPAGE, 0, 0).max(0) as usize + 1;
    let selected = SendMessageW(list, LVM_GETNEXTITEM, usize::MAX, LVNI_SELECTED as LPARAM);
    let mut bounds = RECT {
        left: LVIR_BOUNDS as i32,
        ..zeroed()
    };
    if SendMessageW(
        list,
        LVM_GETITEMRECT,
        top,
        &mut bounds as *mut RECT as LPARAM,
    ) == 0
    {
        return;
    }
    let width = bounds.right - bounds.left;
    let height = bounds.bottom - bounds.top;
    let dc = GetDC(list);
    if dc.is_null() {
        return;
    }
    HISTORY.with(|history| {
        let mut history = history.borrow_mut();
        let Some(state) = history.as_mut() else {
            return;
        };
        let (font, columns, dpi) = (state.font, state.columns, state.dpi as i32);
        for index in top..(top + page).min(count).min(state.records.len()) {
            let key = RowKey {
                index,
                width,
                height,
                selected: selected == index as isize,
            };
            let row = &state.records[index];
            state.row_cache.prepare(dc, key, &|dc, bounds| {
                paint_row(dc, bounds, row, columns, font, dpi, key)
            });
        }
    });
    ReleaseDC(list, dc);
}

unsafe fn draw_row(draw: &DRAWITEMSTRUCT) {
    let index = draw.itemID as usize;
    let key = RowKey {
        index,
        width: draw.rcItem.right - draw.rcItem.left,
        height: draw.rcItem.bottom - draw.rcItem.top,
        selected: draw.itemState & ODS_SELECTED != 0,
    };
    HISTORY.with(|history| {
        let mut history = history.borrow_mut();
        let Some(state) = history.as_mut() else {
            return;
        };
        let Some(row) = state.records.get(index) else {
            return;
        };
        let (font, columns, dpi) = (state.font, state.columns, state.dpi as i32);
        state.row_cache.draw(draw, key, |dc, bounds| {
            paint_row(dc, bounds, row, columns, font, dpi, key)
        });
    });
    if draw.itemState & ODS_FOCUS != 0 {
        DrawFocusRect(draw.hDC, &draw.rcItem);
    }
}
unsafe extern "system" fn history_proc(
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
            let background = CreateSolidBrush(colorref(palette.background));
            FillRect(dc, &paint.rcPaint, background);
            DeleteObject(background);
            let state = HISTORY.with(|history| {
                history
                    .borrow()
                    .as_ref()
                    .map(|state| (state.list, state.font, !state.records.is_empty()))
            });
            if let Some((list, font, has_records)) = state {
                if has_records && IsWindowVisible(list) != 0 {
                    let dpi = GetDpiForWindow(window).max(96) as i32;
                    let mut client: RECT = zeroed();
                    GetClientRect(window, &mut client);
                    let margin = 24 * dpi / 96;
                    let width = client.right - margin * 2;
                    let mut bounds = RECT {
                        left: margin,
                        top: margin + 36 * dpi / 96,
                        right: client.right - margin,
                        bottom: margin + 70 * dpi / 96,
                    };
                    ui::rounded_box(dc, bounds, palette.surface, palette.surface, 12 * dpi / 96);
                    let old_font = SelectObject(dc, font);
                    SetBkMode(dc, TRANSPARENT as i32);
                    SetTextColor(dc, colorref(palette.muted));
                    let mut x = margin;
                    for (title, share) in ["Project", "Started", "Focus time", "Status"]
                        .into_iter()
                        .zip([0.30, 0.27, 0.20, 0.23])
                    {
                        let column = ((width - 22 * dpi / 96).max(1) as f32 * share) as i32;
                        bounds.left = x + 8 * dpi / 96;
                        bounds.right = x + column;
                        DrawTextW(
                            dc,
                            wide(tr(title)).as_ptr(),
                            -1,
                            &mut bounds,
                            DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS,
                        );
                        x += column;
                    }
                    SelectObject(dc, old_font);
                }
            }
            EndPaint(window, &paint);
            0
        }
        WM_ERASEBKGND => 1,
        WM_CTLCOLORSTATIC => {
            let brush =
                HISTORY.with(|history| history.borrow().as_ref().map(|history| history.background));
            if let Some(brush) = brush {
                let is_empty = HISTORY.with(|history| {
                    history
                        .borrow()
                        .as_ref()
                        .is_some_and(|state| state.empty == lparam as HWND)
                });
                SetTextColor(
                    wparam as HDC,
                    colorref(if is_empty {
                        ui::palette().muted
                    } else {
                        ui::palette().ink
                    }),
                );
                SetBkColor(wparam as HDC, colorref(ui::palette().background));
                brush as LRESULT
            } else {
                DefWindowProcW(window, message, wparam, lparam)
            }
        }
        WM_SIZE => {
            if wparam == SIZE_MINIMIZED as usize {
                HISTORY.with(|history| {
                    if let Some(state) = history.borrow_mut().as_mut() {
                        state.row_cache.clear();
                        state.layout_size = None;
                    }
                });
            } else {
                layout(window);
            }
            0
        }

        WM_DRAWITEM => {
            let draw = &*(lparam as *const DRAWITEMSTRUCT);
            if draw.CtlID as usize == LIST {
                draw_row(draw);
                return 1;
            }
            if draw.CtlID as usize != MORE {
                return DefWindowProcW(window, message, wparam, lparam);
            }
            ui::buffered_button(draw, |draw| {
                let palette = ui::palette();
                let brush = CreateSolidBrush(colorref(palette.background));
                FillRect(draw.hDC, &draw.rcItem, brush);
                DeleteObject(brush);
                ui::rounded_box(
                    draw.hDC,
                    draw.rcItem,
                    palette.surface,
                    if draw.itemState & ODS_FOCUS != 0 {
                        palette.ink
                    } else {
                        palette.border
                    },
                    12 * GetDpiForWindow(window) as i32 / 96,
                );
                let mut text = [0u16; 64];
                let count = GetWindowTextW(draw.hwndItem, text.as_mut_ptr(), text.len() as i32);
                let mut bounds = draw.rcItem;
                SetBkMode(draw.hDC, TRANSPARENT as i32);
                SetTextColor(draw.hDC, colorref(palette.ink));
                if let Some(font) =
                    HISTORY.with(|history| history.borrow().as_ref().map(|state| state.font))
                {
                    let old = SelectObject(draw.hDC, font);
                    DrawTextW(
                        draw.hDC,
                        text.as_ptr(),
                        count,
                        &mut bounds,
                        DT_CENTER | DT_VCENTER | DT_SINGLELINE,
                    );
                    SelectObject(draw.hDC, old);
                }
            });
            1
        }

        WM_MEASUREITEM if wparam == LIST => {
            let measure = &mut *(lparam as *mut MEASUREITEMSTRUCT);
            measure.itemHeight = 38 * GetDpiForWindow(window).max(96) / 96;
            1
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
        WM_DESTROY => {
            let history = HISTORY.with(|history| history.borrow_mut().take());
            if let Some(history) = history {
                DeleteObject(history.background);
                if !history.font.is_null() {
                    DeleteObject(history.font);
                }
                if history.row_height != 0 {
                    ImageList_Destroy(history.row_height);
                }
            }
            0
        }
        _ => DefWindowProcW(window, message, wparam, lparam),
    }
}

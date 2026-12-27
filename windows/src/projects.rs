use crate::tray::{self, wide};
use crate::ui::{self, tr};
use luma_windows::sessions::{Project, ProjectColor};
use std::cell::{Cell, RefCell};
use std::io;
use std::mem::{size_of, zeroed};
use std::ptr::{null, null_mut};
use uuid::Uuid;
use windows_sys::Win32::Foundation::{HWND, LPARAM, LRESULT, POINT, RECT, WPARAM};
use windows_sys::Win32::Graphics::Gdi::*;
use windows_sys::Win32::System::LibraryLoader::GetModuleHandleW;
use windows_sys::Win32::UI::Controls::{
    DRAWITEMSTRUCT, EM_SETSEL, ODS_FOCUS, ODS_SELECTED, ODT_BUTTON,
};
use windows_sys::Win32::UI::HiDpi::GetDpiForWindow;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{GetFocus, SetFocus, VK_ESCAPE, VK_RETURN};
use windows_sys::Win32::UI::WindowsAndMessaging::*;

enum Command {
    Select(Option<Uuid>),
    Create,
    Edit(Project),
    Archive(Uuid, bool),
}

unsafe fn add_command(
    menu: HMENU,
    commands: &mut Vec<Command>,
    title: &str,
    flags: u32,
    command: Command,
) {
    commands.push(command);
    AppendMenuW(
        menu,
        flags,
        commands.len(),
        wide(&title.replace('&', "&&")).as_ptr(),
    );
}

unsafe fn attach_menu(parent: HMENU, submenu: HMENU, title: &str) {
    if AppendMenuW(
        parent,
        MF_POPUP,
        submenu as usize,
        wide(&title.replace('&', "&&")).as_ptr(),
    ) == 0
    {
        DestroyMenu(submenu);
    }
}

pub fn show_menu(owner: HWND) {
    unsafe {
        let menu = CreatePopupMenu();
        if menu.is_null() {
            return;
        }
        let projects = tray::projects();
        let selected = tray::selected_project().map(|project| project.id);
        let select_flags = if tray::can_select_project() {
            MF_STRING
        } else {
            MF_GRAYED
        };
        let mut commands = Vec::new();
        add_command(
            menu,
            &mut commands,
            tr("No project"),
            select_flags | if selected.is_none() { MF_CHECKED } else { 0 },
            Command::Select(None),
        );
        for project in projects.iter().filter(|project| !project.archived()) {
            add_command(
                menu,
                &mut commands,
                &project.name,
                select_flags
                    | if selected == Some(project.id) {
                        MF_CHECKED
                    } else {
                        0
                    },
                Command::Select(Some(project.id)),
            );
        }
        AppendMenuW(menu, MF_SEPARATOR, 0, null());
        let manage_flags = if tray::pending_save() {
            MF_GRAYED
        } else {
            MF_STRING
        };
        add_command(
            menu,
            &mut commands,
            tr("New project…"),
            manage_flags,
            Command::Create,
        );
        if !projects.is_empty() {
            let manage = CreatePopupMenu();
            if !manage.is_null() {
                for project in projects.iter().filter(|project| !project.archived()) {
                    let submenu = CreatePopupMenu();
                    if submenu.is_null() {
                        continue;
                    }
                    add_command(
                        submenu,
                        &mut commands,
                        tr("Edit…"),
                        manage_flags,
                        Command::Edit(project.clone()),
                    );
                    let archive_flags = if tray::can_archive(project.id) {
                        MF_STRING
                    } else {
                        MF_GRAYED
                    };
                    add_command(
                        submenu,
                        &mut commands,
                        tr("Archive"),
                        archive_flags,
                        Command::Archive(project.id, true),
                    );
                    attach_menu(manage, submenu, &project.name);
                }
                if projects.iter().any(Project::archived) {
                    let archived = CreatePopupMenu();
                    if !archived.is_null() {
                        for project in projects.iter().filter(|project| project.archived()) {
                            let submenu = CreatePopupMenu();
                            if submenu.is_null() {
                                continue;
                            }
                            add_command(
                                submenu,
                                &mut commands,
                                tr("Restore"),
                                manage_flags,
                                Command::Archive(project.id, false),
                            );
                            add_command(
                                submenu,
                                &mut commands,
                                tr("Edit…"),
                                manage_flags,
                                Command::Edit(project.clone()),
                            );
                            attach_menu(archived, submenu, &project.name);
                        }
                        attach_menu(manage, archived, tr("Archived projects"));
                    }
                }
                attach_menu(menu, manage, tr("Manage projects"));
            }
        }
        let mut cursor: POINT = zeroed();
        if GetCursorPos(&mut cursor) == 0 {
            DestroyMenu(menu);
            return;
        }
        SetForegroundWindow(owner);
        let command = TrackPopupMenu(
            menu,
            TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
            cursor.x,
            cursor.y,
            0,
            owner,
            null(),
        ) as usize;
        DestroyMenu(menu);
        PostMessageW(owner, WM_NULL, 0, 0);
        let Some(command) = command
            .checked_sub(1)
            .and_then(|index| commands.into_iter().nth(index))
        else {
            return;
        };
        match command {
            Command::Select(id) => {
                if let Err(error) = tray::select_project(id) {
                    tray::show_error(&error.to_string());
                }
            }
            Command::Archive(id, archived) => {
                if let Err(error) = tray::archive_project(id, archived) {
                    tray::show_error(&error.to_string());
                }
            }
            Command::Create => {
                if let Err(error) = show_editor(owner, None) {
                    tray::show_error(&error.to_string());
                }
            }
            Command::Edit(project) => {
                if let Err(error) = show_editor(owner, Some(project)) {
                    tray::show_error(&error.to_string());
                }
            }
        }
    }
}

struct Editor {
    window: HWND,
    name: HWND,
    color: HWND,
    id: Option<Uuid>,
    background: HBRUSH,
    font: HFONT,
}

thread_local! {
    static EDITOR: RefCell<Option<Editor>> = const { RefCell::new(None) };
    static REGISTERED: Cell<bool> = const { Cell::new(false) };
}

const SAVE: usize = 1;
const CANCEL: usize = 2;

unsafe fn child(
    parent: HWND,
    class: &str,
    title: &str,
    style: u32,
    exstyle: u32,
    bounds: [i32; 4],
    id: usize,
) -> io::Result<HWND> {
    let dpi = GetDpiForWindow(parent).max(96) as i32;
    let [x, y, width, height] = bounds.map(|value| value * dpi / 96);
    let window = CreateWindowExW(
        exstyle,
        wide(class).as_ptr(),
        wide(title).as_ptr(),
        WS_CHILD | WS_VISIBLE | style,
        x,
        y,
        width,
        height,
        parent,
        id as HMENU,
        GetModuleHandleW(null()),
        null(),
    );
    if window.is_null() {
        return Err(io::Error::last_os_error());
    }
    SendMessageW(
        window,
        WM_SETFONT,
        GetStockObject(DEFAULT_GUI_FONT) as WPARAM,
        1,
    );
    if class == "BUTTON" {
        ui::prepare_button(window);
    }
    Ok(window)
}

unsafe fn show_editor(owner: HWND, project: Option<Project>) -> io::Result<()> {
    let existing = EDITOR.with(|editor| editor.borrow().as_ref().map(|editor| editor.window));
    if let Some(window) = existing {
        ShowWindow(window, SW_SHOW);
        SetForegroundWindow(window);
        return Ok(());
    }
    let class_name = wide("LumaProjectEditor");
    let instance = GetModuleHandleW(null());
    if !REGISTERED.with(Cell::get) {
        let class = WNDCLASSW {
            lpfnWndProc: Some(editor_proc),
            hInstance: instance,
            hCursor: LoadCursorW(null_mut(), IDC_ARROW),
            hbrBackground: null_mut(),
            lpszClassName: class_name.as_ptr(),
            ..zeroed()
        };
        if RegisterClassW(&class) == 0 {
            return Err(io::Error::last_os_error());
        }
        REGISTERED.with(|registered| registered.set(true));
    }
    let dpi = GetDpiForWindow(owner).max(96) as i32;
    let style = WS_POPUP | WS_CAPTION | WS_SYSMENU;
    let exstyle = WS_EX_DLGMODALFRAME | WS_EX_CONTROLPARENT;
    let mut bounds = windows_sys::Win32::Foundation::RECT {
        left: 0,
        top: 0,
        right: 340 * dpi / 96,
        bottom: 180 * dpi / 96,
    };
    windows_sys::Win32::UI::HiDpi::AdjustWindowRectExForDpi(
        &mut bounds,
        style,
        0,
        exstyle,
        dpi as u32,
    );
    let (width, height) = (bounds.right - bounds.left, bounds.bottom - bounds.top);
    let mut cursor: POINT = zeroed();
    GetCursorPos(&mut cursor);
    let mut owner_rect: RECT = zeroed();
    let center = if IsWindowVisible(owner) != 0
        && IsIconic(owner) == 0
        && GetWindowRect(owner, &mut owner_rect) != 0
    {
        POINT {
            x: (owner_rect.left + owner_rect.right) / 2,
            y: (owner_rect.top + owner_rect.bottom) / 2,
        }
    } else {
        cursor
    };
    let monitor = MonitorFromPoint(center, MONITOR_DEFAULTTONEAREST);
    let mut info: MONITORINFO = zeroed();
    info.cbSize = size_of::<MONITORINFO>() as u32;
    let (mut x, mut y) = (center.x - width / 2, center.y - height / 2);
    if GetMonitorInfoW(monitor, &mut info) != 0 {
        x = x.clamp(
            info.rcWork.left,
            (info.rcWork.right - width).max(info.rcWork.left),
        );
        y = y.clamp(
            info.rcWork.top,
            (info.rcWork.bottom - height).max(info.rcWork.top),
        );
    }
    let window = CreateWindowExW(
        exstyle,
        class_name.as_ptr(),
        wide(if project.is_some() {
            tr("Edit project")
        } else {
            tr("New project")
        })
        .as_ptr(),
        style,
        x,
        y,
        width,
        height,
        owner,
        null_mut(),
        instance,
        null(),
    );
    if window.is_null() {
        return Err(io::Error::last_os_error());
    }
    let controls = (|| -> io::Result<(HWND, HWND)> {
        child(
            window,
            "STATIC",
            tr("Project name"),
            0,
            0,
            [18, 12, 300, 20],
            5,
        )?;
        let name = child(
            window,
            "EDIT",
            project.as_ref().map_or("", |project| &project.name),
            WS_TABSTOP | ES_AUTOHSCROLL as u32,
            WS_EX_CLIENTEDGE,
            [18, 35, 304, 26],
            3,
        )?;
        child(window, "STATIC", tr("Color"), 0, 0, [18, 70, 300, 20], 6)?;
        let color = child(
            window,
            "COMBOBOX",
            "",
            WS_TABSTOP | CBS_DROPDOWNLIST as u32 | WS_VSCROLL,
            0,
            [18, 91, 304, 150],
            4,
        )?;
        for project_color in ProjectColor::ALL {
            SendMessageW(
                color,
                CB_ADDSTRING,
                0,
                wide(tr(project_color.label())).as_ptr() as LPARAM,
            );
        }
        let initial = project.as_ref().map_or(
            ProjectColor::ALL[tray::projects().len() % ProjectColor::ALL.len()],
            |project| project.color,
        );
        let index = ProjectColor::ALL
            .iter()
            .position(|color| *color == initial)
            .unwrap_or(0);
        SendMessageW(color, CB_SETCURSEL, index, 0);
        child(
            window,
            "BUTTON",
            tr("Save"),
            WS_TABSTOP | BS_OWNERDRAW as u32,
            0,
            [158, 136, 78, 28],
            SAVE,
        )?;
        child(
            window,
            "BUTTON",
            tr("Cancel"),
            WS_TABSTOP | BS_OWNERDRAW as u32,
            0,
            [244, 136, 78, 28],
            CANCEL,
        )?;
        Ok((name, color))
    })();
    let (name, color) = match controls {
        Ok(controls) => controls,
        Err(error) => {
            DestroyWindow(window);
            return Err(error);
        }
    };
    let background = CreateSolidBrush(ui::colorref(ui::palette().surface));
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
    if !font.is_null() {
        for id in [3, 4, 5, 6, SAVE as i32, CANCEL as i32] {
            SendMessageW(GetDlgItem(window, id), WM_SETFONT, font as WPARAM, 0);
        }
    }
    EDITOR.with(|editor| {
        *editor.borrow_mut() = Some(Editor {
            window,
            name,
            color,
            id: project.map(|project| project.id),
            background,
            font,
        })
    });
    appearance_changed();
    ShowWindow(window, SW_SHOW);
    SetForegroundWindow(window);
    SetFocus(name);
    SendMessageW(name, EM_SETSEL, 0, -1);
    Ok(())
}

pub(crate) fn handle_message(message: &mut MSG) -> bool {
    let editor = EDITOR.with(|editor| {
        editor
            .borrow()
            .as_ref()
            .map(|editor| (editor.window, editor.color))
    });
    let Some((window, color)) = editor else {
        return false;
    };
    unsafe {
        if message.hwnd != window && IsChild(window, message.hwnd) == 0 {
            return false;
        }
        if message.message == WM_KEYDOWN && SendMessageW(color, CB_GETDROPPEDSTATE, 0, 0) == 0 {
            let command = match message.wParam as u16 {
                VK_RETURN if GetDlgCtrlID(GetFocus()) == CANCEL as i32 => CANCEL,
                VK_RETURN => SAVE,
                VK_ESCAPE => CANCEL,
                _ => 0,
            };
            if command != 0 {
                SendMessageW(window, WM_COMMAND, command, 0);
                return true;
            }
        }
        IsDialogMessageW(window, message) != 0
    }
}

pub fn close() {
    if let Some(window) = EDITOR.with(|editor| editor.borrow().as_ref().map(|editor| editor.window))
    {
        unsafe {
            DestroyWindow(window);
        }
    }
}

pub(crate) fn verify_editor(owner: HWND) -> io::Result<()> {
    unsafe {
        show_editor(owner, None)?;
        let window = EDITOR
            .with(|editor| editor.borrow().as_ref().map(|editor| editor.window))
            .ok_or_else(|| io::Error::other("Project editor did not open"))?;
        for id in [SAVE, CANCEL] {
            let button = GetDlgItem(window, id as i32);
            if button.is_null()
                || IsWindowVisible(button) == 0
                || GetWindowLongPtrW(button, GWL_STYLE) & BS_TYPEMASK as isize
                    != BS_OWNERDRAW as isize
            {
                close();
                return Err(io::Error::other(
                    "Project editor action button is not themed",
                ));
            }
        }
        RedrawWindow(
            window,
            null(),
            null_mut(),
            RDW_INVALIDATE | RDW_ALLCHILDREN | RDW_UPDATENOW | RDW_ERASE,
        );
        close();
        Ok(())
    }
}

pub fn appearance_changed() {
    let active = EDITOR.with(|editor| {
        editor
            .borrow()
            .as_ref()
            .map(|editor| (editor.window, editor.color, editor.id))
    });
    let Some((window, combo, id)) = active else {
        return;
    };
    unsafe {
        let palette = ui::palette();
        let brush = CreateSolidBrush(ui::colorref(palette.surface));
        if !brush.is_null() {
            let old = EDITOR.with(|editor| {
                std::mem::replace(
                    &mut editor
                        .borrow_mut()
                        .as_mut()
                        .expect("editor open")
                        .background,
                    brush,
                )
            });
            if !old.is_null() {
                DeleteObject(old);
            }
        }
        let hwnd = windows::Win32::Foundation::HWND(window);
        let dark = i32::from(palette.dark);
        let caption = ui::colorref(palette.surface);
        let ink = ui::colorref(palette.ink);
        use windows::Win32::Graphics::Dwm::*;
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
        SetWindowTextW(
            window,
            wide(tr(if id.is_some() {
                "Edit project"
            } else {
                "New project"
            }))
            .as_ptr(),
        );
        for (control, title) in [
            (5, "Project name"),
            (6, "Color"),
            (SAVE as i32, "Save"),
            (CANCEL as i32, "Cancel"),
        ] {
            SetWindowTextW(GetDlgItem(window, control), wide(tr(title)).as_ptr());
        }
        let current = SendMessageW(combo, CB_GETCURSEL, 0, 0);
        SendMessageW(combo, CB_RESETCONTENT, 0, 0);
        for color in ProjectColor::ALL {
            SendMessageW(
                combo,
                CB_ADDSTRING,
                0,
                wide(tr(color.label())).as_ptr() as LPARAM,
            );
        }
        SendMessageW(combo, CB_SETCURSEL, current.max(0) as WPARAM, 0);
        windows_sys::Win32::Graphics::Gdi::InvalidateRect(window, null(), 1);
    }
}

unsafe fn save_editor(window: HWND) {
    let editor = EDITOR.with(|editor| {
        editor
            .borrow()
            .as_ref()
            .map(|editor| (editor.name, editor.color, editor.id))
    });
    let Some((name, color, id)) = editor else {
        return;
    };
    let length = GetWindowTextLengthW(name).max(0) as usize;
    let mut text = vec![0u16; length + 1];
    let length = GetWindowTextW(name, text.as_mut_ptr(), text.len() as i32).max(0) as usize;
    let name_text = String::from_utf16_lossy(&text[..length]);
    if name_text.trim().is_empty() {
        MessageBoxW(
            window,
            wide(tr("Enter a project name.")).as_ptr(),
            wide("Luma").as_ptr(),
            MB_OK | MB_ICONWARNING,
        );
        SetFocus(name);
        return;
    }
    let index = SendMessageW(color, CB_GETCURSEL, 0, 0);
    let color = ProjectColor::ALL
        .get(index as usize)
        .copied()
        .unwrap_or_default();
    match tray::save_project(id, &name_text, color) {
        Ok(true) => {
            DestroyWindow(window);
        }
        Ok(false) => {
            MessageBoxW(
                window,
                wide(tr("The project is no longer available.")).as_ptr(),
                wide("Luma").as_ptr(),
                MB_OK | MB_ICONWARNING,
            );
        }
        Err(error) => {
            MessageBoxW(
                window,
                wide(&error.to_string()).as_ptr(),
                wide("Luma").as_ptr(),
                MB_OK | MB_ICONERROR,
            );
        }
    }
}

unsafe extern "system" fn editor_proc(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match message {
        WM_DRAWITEM => {
            let draw = &*(lparam as *const DRAWITEMSTRUCT);
            if draw.CtlType != ODT_BUTTON {
                return DefWindowProcW(window, message, wparam, lparam);
            }
            ui::buffered_button(draw, |draw| {
                let palette = ui::palette();
                let primary = draw.CtlID as usize == SAVE;
                let pressed = draw.itemState & ODS_SELECTED != 0;
                let fill = if pressed {
                    palette.border
                } else if primary {
                    palette.focus
                } else {
                    palette.sidebar
                };
                let border = if draw.itemState & ODS_FOCUS != 0 {
                    palette.ink
                } else {
                    fill
                };
                let background = CreateSolidBrush(ui::colorref(palette.surface));
                FillRect(draw.hDC, &draw.rcItem, background);
                DeleteObject(background);
                ui::rounded_box(
                    draw.hDC,
                    draw.rcItem,
                    fill,
                    border,
                    12 * GetDpiForWindow(window).max(96) as i32 / 96,
                );
                let font = SendMessageW(draw.hwndItem, WM_GETFONT, 0, 0) as HFONT;
                let old = SelectObject(draw.hDC, font);
                let mut bounds = draw.rcItem;
                SetBkMode(draw.hDC, TRANSPARENT as i32);
                SetTextColor(
                    draw.hDC,
                    ui::colorref(if primary && !pressed {
                        palette.control_ink()
                    } else {
                        palette.ink
                    }),
                );
                DrawTextW(
                    draw.hDC,
                    wide(tr(if primary { "Save" } else { "Cancel" })).as_ptr(),
                    -1,
                    &mut bounds,
                    DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX,
                );
                SelectObject(draw.hDC, old);
            });
            1
        }
        WM_ERASEBKGND => {
            let brush =
                EDITOR.with(|editor| editor.borrow().as_ref().map(|editor| editor.background));
            if let Some(brush) = brush {
                let mut bounds: RECT = zeroed();
                GetClientRect(window, &mut bounds);
                FillRect(wparam as HDC, &bounds, brush);
                1
            } else {
                DefWindowProcW(window, message, wparam, lparam)
            }
        }
        WM_CTLCOLORSTATIC | WM_CTLCOLOREDIT | WM_CTLCOLORLISTBOX | WM_CTLCOLORBTN => {
            let brush =
                EDITOR.with(|editor| editor.borrow().as_ref().map(|editor| editor.background));
            if let Some(brush) = brush {
                let palette = ui::palette();
                SetTextColor(wparam as HDC, ui::colorref(palette.ink));
                SetBkColor(wparam as HDC, ui::colorref(palette.surface));
                brush as LRESULT
            } else {
                DefWindowProcW(window, message, wparam, lparam)
            }
        }
        WM_COMMAND if wparam & 0xffff == SAVE => {
            save_editor(window);
            0
        }
        WM_COMMAND if wparam & 0xffff == CANCEL => {
            DestroyWindow(window);
            0
        }
        WM_DESTROY => {
            let editor = EDITOR.with(|editor| editor.borrow_mut().take());
            if let Some(editor) = editor {
                if !editor.background.is_null() {
                    DeleteObject(editor.background);
                }
                if !editor.font.is_null() {
                    DeleteObject(editor.font);
                }
            }
            0
        }
        _ => DefWindowProcW(window, message, wparam, lparam),
    }
}

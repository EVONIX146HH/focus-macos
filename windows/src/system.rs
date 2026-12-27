use crate::tray::wide;
use luma_windows::timer::Phase;
use std::io;
use std::mem::{size_of, zeroed};
use std::os::windows::ffi::OsStrExt;
use std::ptr::{null, null_mut};
use windows_sys::Win32::Foundation::{
    ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND, ERROR_SUCCESS, HWND,
};
use windows_sys::Win32::Globalization::GetUserDefaultUILanguage;
use windows_sys::Win32::Graphics::Gdi::{
    CreateBitmap, CreateDIBSection, DeleteObject, BITMAPINFO, BITMAPINFOHEADER, BI_RGB,
    DIB_RGB_COLORS,
};
use windows_sys::Win32::System::Diagnostics::Debug::MessageBeep;
use windows_sys::Win32::System::LibraryLoader::{FindResourceW, GetModuleHandleW};
use windows_sys::Win32::System::Registry::*;
use windows_sys::Win32::UI::Shell::{
    Shell_NotifyIconW, NIF_INFO, NIIF_INFO, NIIF_NOSOUND, NIIF_RESPECT_QUIET_TIME, NIM_MODIFY,
    NOTIFYICONDATAW,
};
use windows_sys::Win32::UI::WindowsAndMessaging::{
    CreateIconIndirect, LoadIconW, HICON, ICONINFO, IDI_APPLICATION, MB_ICONASTERISK,
    MB_ICONEXCLAMATION,
};

const RUN_KEY: &str = "Software\\Microsoft\\Windows\\CurrentVersion\\Run";
const RUN_VALUE: &str = "Luma.Windows";

pub fn application_icon() -> HICON {
    unsafe {
        let icon = LoadIconW(GetModuleHandleW(null()), 1usize as *const u16);
        if icon.is_null() {
            LoadIconW(null_mut(), IDI_APPLICATION)
        } else {
            icon
        }
    }
}

pub fn verify_resources() -> io::Result<()> {
    unsafe {
        let module = GetModuleHandleW(null());
        for kind in [14usize, 16, 24] {
            if FindResourceW(module, 1usize as *const u16, kind as *const u16).is_null() {
                return Err(io::Error::other(format!(
                    "Missing executable resource type {kind}"
                )));
            }
        }
    }
    Ok(())
}

pub fn system_dark() -> bool {
    let mut value: u32 = 1;
    let mut size = size_of::<u32>() as u32;
    unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            wide("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize").as_ptr(),
            wide("AppsUseLightTheme").as_ptr(),
            RRF_RT_REG_DWORD,
            null_mut(),
            (&mut value as *mut u32).cast(),
            &mut size,
        );
    }
    value == 0
}

pub fn system_russian() -> bool {
    unsafe { GetUserDefaultUILanguage() & 0x03ff == 0x19 }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Autostart {
    Disabled,
    Registered,
    PathChanged,
}
impl Autostart {
    pub fn enabled(self) -> bool {
        self != Self::Disabled
    }
    pub fn label(self) -> &'static str {
        match self {
            Self::Disabled => "Disabled",
            Self::Registered => "Registered",
            Self::PathChanged => "Executable moved",
        }
    }
}

fn startup_command() -> io::Result<Vec<u16>> {
    let executable = std::env::current_exe()?;
    let mut command = vec![b'"' as u16];
    command.extend(executable.as_os_str().encode_wide());
    command.push(b'"' as u16);
    command.extend(" --autostart".encode_utf16());
    command.push(0);
    if command.len() > 260 {
        return Err(io::Error::other(
            "The executable path is too long for Windows startup registration.",
        ));
    }
    Ok(command)
}

pub fn autostart_status() -> io::Result<Autostart> {
    autostart_status_for(RUN_VALUE)
}

fn autostart_status_for(name: &str) -> io::Result<Autostart> {
    let mut bytes = 0u32;
    let status = unsafe {
        RegGetValueW(
            HKEY_CURRENT_USER,
            wide(RUN_KEY).as_ptr(),
            wide(name).as_ptr(),
            RRF_RT_REG_SZ,
            null_mut(),
            null_mut(),
            &mut bytes,
        )
    };
    match status {
        ERROR_SUCCESS => {
            if bytes <= 2 {
                return Ok(Autostart::Disabled);
            }
            if bytes > 1024 {
                return Ok(Autostart::PathChanged);
            }
            let mut command = vec![0u16; bytes.div_ceil(2) as usize];
            let status = unsafe {
                RegGetValueW(
                    HKEY_CURRENT_USER,
                    wide(RUN_KEY).as_ptr(),
                    wide(name).as_ptr(),
                    RRF_RT_REG_SZ,
                    null_mut(),
                    command.as_mut_ptr().cast(),
                    &mut bytes,
                )
            };
            if status != ERROR_SUCCESS {
                return Err(io::Error::from_raw_os_error(status as i32));
            }
            Ok(
                if startup_command().is_ok_and(|expected| {
                    String::from_utf16_lossy(&command)
                        .trim_end_matches('\0')
                        .eq_ignore_ascii_case(
                            String::from_utf16_lossy(&expected).trim_end_matches('\0'),
                        )
                }) {
                    Autostart::Registered
                } else {
                    Autostart::PathChanged
                },
            )
        }
        ERROR_FILE_NOT_FOUND | ERROR_PATH_NOT_FOUND => Ok(Autostart::Disabled),
        code => Err(io::Error::from_raw_os_error(code as i32)),
    }
}

struct Key(HKEY);
impl Drop for Key {
    fn drop(&mut self) {
        unsafe {
            RegCloseKey(self.0);
        }
    }
}

pub fn set_autostart(enabled: bool) -> io::Result<()> {
    set_autostart_for(RUN_VALUE, enabled)
}

fn set_autostart_for(value: &str, enabled: bool) -> io::Result<()> {
    let command = enabled.then(startup_command).transpose()?;
    unsafe {
        let mut handle = null_mut();
        let code = if enabled {
            RegCreateKeyExW(
                HKEY_CURRENT_USER,
                wide(RUN_KEY).as_ptr(),
                0,
                null(),
                REG_OPTION_NON_VOLATILE,
                KEY_SET_VALUE,
                null(),
                &mut handle,
                null_mut(),
            )
        } else {
            RegOpenKeyExW(
                HKEY_CURRENT_USER,
                wide(RUN_KEY).as_ptr(),
                0,
                KEY_SET_VALUE,
                &mut handle,
            )
        };
        if !enabled && matches!(code, ERROR_FILE_NOT_FOUND | ERROR_PATH_NOT_FOUND) {
            return Ok(());
        }
        if code != ERROR_SUCCESS {
            return Err(io::Error::from_raw_os_error(code as i32));
        }
        let key = Key(handle);
        let name = wide(value);
        let result = if let Some(command) = command {
            RegSetValueExW(
                key.0,
                name.as_ptr(),
                0,
                REG_SZ,
                command.as_ptr().cast(),
                (command.len() * 2) as u32,
            )
        } else {
            RegDeleteValueW(key.0, name.as_ptr())
        };
        if result == ERROR_SUCCESS || !enabled && result == ERROR_FILE_NOT_FOUND {
            Ok(())
        } else {
            Err(io::Error::from_raw_os_error(result as i32))
        }
    }
}

pub(crate) fn verify_autostart() -> io::Result<()> {
    let value = format!("Luma.Windows.Verification.{}", uuid::Uuid::new_v4());
    let result = set_autostart_for(&value, true).and_then(|_| {
        let status = autostart_status_for(&value)?;
        if status == Autostart::Registered {
            Ok(())
        } else {
            Err(io::Error::other(format!(
                "Windows startup registration was {status:?} after writing the test value"
            )))
        }
    });
    // Always remove the temporary value; the production Luma.Windows value is untouched.
    let cleanup = set_autostart_for(&value, false);
    result?;
    cleanup?;
    if autostart_status_for(&value)? != Autostart::Disabled {
        return Err(io::Error::other(
            "Temporary startup registration was not removed",
        ));
    }
    Ok(())
}

pub fn play_sound(phase: Phase) -> bool {
    unsafe {
        MessageBeep(if phase == Phase::Focus {
            MB_ICONASTERISK
        } else {
            MB_ICONEXCLAMATION
        }) != 0
    }
}

/// Create a small antialiased spark icon only when its palette changes.
/// The caller owns the icon; temporary bitmaps are released here.
pub fn themed_icon(background: u32, accent: u32) -> HICON {
    const SIZE: usize = 32;
    unsafe {
        let info = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: SIZE as i32,
                biHeight: -(SIZE as i32),
                biPlanes: 1,
                biBitCount: 32,
                biCompression: BI_RGB,
                ..zeroed()
            },
            ..zeroed()
        };
        let mut bits = null_mut();
        let bitmap = CreateDIBSection(null_mut(), &info, DIB_RGB_COLORS, &mut bits, null_mut(), 0);
        if bitmap.is_null() || bits.is_null() {
            if !bitmap.is_null() {
                DeleteObject(bitmap);
            }
            return null_mut();
        }
        let pixels = std::slice::from_raw_parts_mut(bits.cast::<u32>(), SIZE * SIZE);
        let mut mask = [0u8; SIZE * 4];
        for y in 0..SIZE {
            for x in 0..SIZE {
                let mut channels = [0u32; 4];
                for sy in 0..4 {
                    for sx in 0..4 {
                        let px = x as f32 + (sx as f32 + 0.5) / 4.0 - 16.0;
                        let py = y as f32 + (sy as f32 + 0.5) / 4.0 - 16.0;
                        let corner_x = (px.abs() - 10.0).max(0.0);
                        let corner_y = (py.abs() - 10.0).max(0.0);
                        if corner_x * corner_x + corner_y * corner_y > 25.0 {
                            continue;
                        }
                        let spark = (px.abs() / 11.5).sqrt() + (py.abs() / 11.5).sqrt() <= 1.0;
                        let dot = (px - 7.5) * (px - 7.5) + (py + 7.5) * (py + 7.5) <= 2.0;
                        let rgb = if spark || dot { accent } else { background };
                        channels[0] += rgb & 255;
                        channels[1] += (rgb >> 8) & 255;
                        channels[2] += (rgb >> 16) & 255;
                        channels[3] += 255;
                    }
                }
                let [b, g, r, a] = channels.map(|channel| channel / 16);
                pixels[y * SIZE + x] = a << 24 | r << 16 | g << 8 | b;
                if a == 0 {
                    mask[(SIZE - 1 - y) * 4 + x / 8] |= 0x80 >> (x % 8);
                }
            }
        }
        let monochrome = CreateBitmap(SIZE as i32, SIZE as i32, 1, 1, mask.as_ptr().cast());
        let icon = if monochrome.is_null() {
            null_mut()
        } else {
            let icon = CreateIconIndirect(&ICONINFO {
                fIcon: 1,
                xHotspot: 0,
                yHotspot: 0,
                hbmMask: monochrome,
                hbmColor: bitmap,
            });
            DeleteObject(monochrome);
            icon
        };
        DeleteObject(bitmap);
        icon
    }
}

pub fn notify(window: HWND, title: &str, body: &str) -> bool {
    if window.is_null() {
        return false;
    }
    unsafe {
        let mut icon: NOTIFYICONDATAW = std::mem::zeroed();
        icon.cbSize = size_of::<NOTIFYICONDATAW>() as u32;
        icon.hWnd = window;
        icon.uID = 1;
        icon.uFlags = NIF_INFO;
        icon.dwInfoFlags = NIIF_INFO | NIIF_NOSOUND | NIIF_RESPECT_QUIET_TIME;
        for (destination, source) in icon
            .szInfoTitle
            .iter_mut()
            .take(63)
            .zip(title.encode_utf16())
        {
            *destination = source;
        }
        for (destination, source) in icon.szInfo.iter_mut().take(255).zip(body.encode_utf16()) {
            *destination = source;
        }
        Shell_NotifyIconW(NIM_MODIFY, &icon) != 0
    }
}

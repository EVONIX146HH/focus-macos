use luma_windows::preferences::{Shortcut, ShortcutAction};
use std::cell::Cell;
use windows_sys::Win32::Foundation::HWND;
use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
    RegisterHotKey, UnregisterHotKey, MOD_NOREPEAT,
};

const BASE: i32 = 0x100;

thread_local! {
    static REGISTERED: Cell<u8> = const { Cell::new(0) };
    static UNAVAILABLE: Cell<u8> = const { Cell::new(0) };
}

pub fn configure(window: HWND, shortcuts: &[Option<Shortcut>; 6]) {
    suspend(window);
    if window.is_null() {
        return;
    }
    let mut registered = 0u8;
    let mut unavailable = 0u8;
    for (index, shortcut) in shortcuts.iter().enumerate() {
        let Some(shortcut) = shortcut else {
            continue;
        };
        if unsafe {
            RegisterHotKey(
                window,
                BASE + index as i32,
                shortcut.modifiers | MOD_NOREPEAT,
                shortcut.key,
            )
        } != 0
        {
            registered |= 1 << index;
        } else {
            unavailable |= 1 << index;
        }
    }
    REGISTERED.with(|state| state.set(registered));
    UNAVAILABLE.with(|state| state.set(unavailable));
}

pub fn suspend(window: HWND) {
    let previous = REGISTERED.with(|state| state.replace(0));
    if !window.is_null() {
        for index in 0..6 {
            if previous & (1 << index) != 0 {
                unsafe {
                    UnregisterHotKey(window, BASE + index);
                }
            }
        }
    }
}

pub fn unavailable(action: ShortcutAction) -> bool {
    UNAVAILABLE.with(|state| state.get() & (1 << action.index()) != 0)
}

pub fn action(id: usize) -> Option<ShortcutAction> {
    let index = id.checked_sub(BASE as usize)?;
    let action = *ShortcutAction::ALL.get(index)?;
    REGISTERED.with(|registered| (registered.get() & (1 << index) != 0).then_some(action))
}

pub(crate) fn registered_id(action: ShortcutAction) -> Option<usize> {
    let id = BASE as usize + action.index();
    self::action(id).map(|_| id)
}

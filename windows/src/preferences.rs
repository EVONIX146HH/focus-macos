use crate::timer::{Configuration, Phase};
use serde::{Deserialize, Serialize};
use std::time::Duration;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Intervals {
    pub focus_minutes: u32,
    pub short_break_minutes: u32,
    pub long_break_minutes: u32,
    pub sessions_per_cycle: u32,
}

impl Default for Intervals {
    fn default() -> Self {
        Self {
            focus_minutes: 25,
            short_break_minutes: 5,
            long_break_minutes: 15,
            sessions_per_cycle: 4,
        }
    }
}

impl Intervals {
    pub fn normalized(self) -> Self {
        Self {
            focus_minutes: self.focus_minutes.clamp(1, 180),
            short_break_minutes: self.short_break_minutes.clamp(1, 180),
            long_break_minutes: self.long_break_minutes.clamp(1, 180),
            sessions_per_cycle: self.sessions_per_cycle.clamp(1, 20),
        }
    }
    pub fn configuration(self) -> Configuration {
        let value = self.normalized();
        Configuration {
            focus: Duration::from_secs(value.focus_minutes as u64 * 60),
            short_break: Duration::from_secs(value.short_break_minutes as u64 * 60),
            long_break: Duration::from_secs(value.long_break_minutes as u64 * 60),
            sessions_per_cycle: value.sessions_per_cycle,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Notifications {
    pub enabled: bool,
    pub focus_finished: bool,
    pub break_finished: bool,
    pub sound: bool,
}
impl Default for Notifications {
    fn default() -> Self {
        Self {
            enabled: false,
            focus_finished: true,
            break_finished: true,
            sound: true,
        }
    }
}
impl Notifications {
    pub fn includes(self, phase: Phase) -> bool {
        self.enabled
            && if phase == Phase::Focus {
                self.focus_finished
            } else {
                self.break_finished
            }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Theme {
    #[default]
    Solar,
    Prism,
    Beam,
}
impl Theme {
    pub const ALL: [Self; 3] = [Self::Solar, Self::Prism, Self::Beam];
    pub fn label(self) -> &'static str {
        match self {
            Self::Solar => "Solar",
            Self::Prism => "Prism",
            Self::Beam => "Beam",
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Appearance {
    #[default]
    System,
    Light,
    Dark,
}
impl Appearance {
    pub const ALL: [Self; 3] = [Self::System, Self::Light, Self::Dark];
    pub fn label(self) -> &'static str {
        match self {
            Self::System => "System",
            Self::Light => "Light",
            Self::Dark => "Dark",
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Language {
    #[default]
    English,
    Russian,
    System,
}
impl Language {
    pub const ALL: [Self; 3] = [Self::English, Self::Russian, Self::System];
    pub fn label(self) -> &'static str {
        match self {
            Self::English => "English",
            Self::Russian => "Русский",
            Self::System => "System",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Palette {
    pub focus: u32,
    pub rest: u32,
    pub ink: u32,
    pub background: u32,
    pub surface: u32,
    pub sidebar: u32,
    pub border: u32,
    pub timer_focus: [u32; 2],
    pub timer_break: [u32; 2],
    pub muted: u32,
    pub dark: bool,
}
impl Palette {
    pub fn accent(self, phase: Phase) -> u32 {
        if phase == Phase::Focus {
            self.focus
        } else {
            self.rest
        }
    }
    pub fn control_ink(self) -> u32 {
        if self.dark {
            0x30251e
        } else {
            0xffffff
        }
    }
}
impl Theme {
    pub fn palette(self, dark: bool) -> Palette {
        let (focus, rest, ink, background, surface, sidebar, border, timer_focus, timer_break) =
            match (self, dark) {
                (Self::Solar, true) => (
                    0xffbd83,
                    0x74d7b0,
                    0xfff5e9,
                    0x211b2b,
                    0x302938,
                    0x221c2a,
                    0x463a48,
                    [0x5e3b40, 0x211a2d],
                    [0x285a4b, 0x182b33],
                ),
                (Self::Solar, false) => (
                    0x9e512e,
                    0x28775f,
                    0x3c292e,
                    0xf5ece6,
                    0xfffaf6,
                    0xf2e7e2,
                    0xe4d7d0,
                    [0xfff1d9, 0xe8c1be],
                    [0xe7f5e9, 0xbcdccf],
                ),
                (Self::Prism, true) => (
                    0xb3b0ff,
                    0x7ee1cf,
                    0xf1f0ff,
                    0x1c2033,
                    0x282b40,
                    0x1d2032,
                    0x41445f,
                    [0x44427d, 0x172438],
                    [0x225c5a, 0x172a3b],
                ),
                (Self::Prism, false) => (
                    0x5e54ba,
                    0x217b6c,
                    0x2c2d4d,
                    0xebedf9,
                    0xfafaff,
                    0xe8eaf5,
                    0xd8d9eb,
                    [0xe1ddff, 0xc8dde9],
                    [0xe2f8f3, 0xb8dede],
                ),
                (Self::Beam, true) => (
                    0x82ddff,
                    0x96d6ae,
                    0xeaf1f5,
                    0x1d252b,
                    0x252d34,
                    0x1b2228,
                    0x39434a,
                    [0x2b3841, 0x171f26],
                    [0x2c4539, 0x192829],
                ),
                (Self::Beam, false) => (
                    0x1b729a,
                    0x397d59,
                    0x23333d,
                    0xeaf0f3,
                    0xfafcfd,
                    0xe1e9ed,
                    0xd3dce2,
                    [0xf4f8fa, 0xd6e5ec],
                    [0xeef5ef, 0xd3e5d9],
                ),
            };
        let blend = |shift: u32| -> u32 {
            let a = (ink >> shift) & 255u32;
            let b = (background >> shift) & 255u32;
            (a * 65u32 + b * 35u32) / 100u32
        };
        let muted = blend(16) << 16 | blend(8) << 8 | blend(0);
        Palette {
            focus,
            rest,
            ink,
            background,
            surface,
            sidebar,
            border,
            timer_focus,
            timer_break,
            muted,
            dark,
        }
    }
}

pub const MOD_ALT: u32 = 1;
pub const MOD_CTRL: u32 = 2;
pub const MOD_SHIFT: u32 = 4;
pub const MOD_WIN: u32 = 8;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub struct Shortcut {
    pub key: u32,
    pub modifiers: u32,
}
impl Shortcut {
    pub fn valid(self) -> bool {
        (1..=0xfe).contains(&self.key)
            && !matches!(self.key, 0x10..=0x12 | 0x1b | 0x5b..=0x5c | 0xa0..=0xa5)
            && self.modifiers & !15 == 0
            && self.modifiers & (MOD_ALT | MOD_CTRL | MOD_WIN) != 0
    }
    pub fn display(self) -> String {
        let mut parts = Vec::new();
        for (mask, label) in [
            (MOD_CTRL, "Ctrl"),
            (MOD_ALT, "Alt"),
            (MOD_SHIFT, "Shift"),
            (MOD_WIN, "Win"),
        ] {
            if self.modifiers & mask != 0 {
                parts.push(label.to_owned());
            }
        }
        let label = match self.key {
            0x30..=0x39 | 0x41..=0x5a => char::from_u32(self.key).unwrap_or('?').to_string(),
            0x70..=0x87 => format!("F{}", self.key - 0x6f),
            0x20 => "Space".to_owned(),
            0x0d => "Enter".to_owned(),
            0x09 => "Tab".to_owned(),
            0x25 => "Left".to_owned(),
            0x26 => "Up".to_owned(),
            0x27 => "Right".to_owned(),
            0x28 => "Down".to_owned(),
            0x2e => "Delete".to_owned(),
            0x08 => "Backspace".to_owned(),
            0x21 => "Page Up".to_owned(),
            0x22 => "Page Down".to_owned(),
            0x23 => "End".to_owned(),
            0x24 => "Home".to_owned(),
            0x60..=0x69 => format!("Num {}", self.key - 0x60),
            0xba => ";".to_owned(),
            0xbb => "=".to_owned(),
            0xbc => ",".to_owned(),
            0xbd => "-".to_owned(),
            0xbe => ".".to_owned(),
            0xbf => "/".to_owned(),
            0xc0 => "`".to_owned(),
            0xdb => "[".to_owned(),
            0xdc => "\\".to_owned(),
            0xdd => "]".to_owned(),
            0xde => "'".to_owned(),
            key => format!("VK {key:02X}"),
        };
        parts.push(label);
        parts.join(" + ")
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ShortcutAction {
    Toggle,
    Reset,
    Skip,
    Timer,
    Analytics,
    Settings,
}
impl ShortcutAction {
    pub const ALL: [Self; 6] = [
        Self::Toggle,
        Self::Reset,
        Self::Skip,
        Self::Timer,
        Self::Analytics,
        Self::Settings,
    ];
    pub fn index(self) -> usize {
        self as usize
    }
    pub fn label(self) -> &'static str {
        match self {
            Self::Toggle => "Start / Pause",
            Self::Reset => "Reset timer",
            Self::Skip => "Next interval",
            Self::Timer => "Open timer",
            Self::Analytics => "Open analytics",
            Self::Settings => "Open settings",
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct Preferences {
    pub intervals: Intervals,
    pub notifications: Notifications,
    pub theme: Theme,
    pub appearance: Appearance,
    pub language: Language,
    pub shortcuts: [Option<Shortcut>; 6],
}
impl Preferences {
    pub fn normalized(mut self) -> Self {
        self.intervals = self.intervals.normalized();
        for index in 0..self.shortcuts.len() {
            if let Some(shortcut) = self.shortcuts[index] {
                if !shortcut.valid() || self.shortcuts[..index].contains(&Some(shortcut)) {
                    self.shortcuts[index] = None;
                }
            }
        }
        self
    }
}

use chrono::{Datelike, NaiveDate};
use luma_windows::analytics::{Period, Selection, MONTHS};
use luma_windows::preferences::{Appearance, Language, Palette, Preferences, Theme};
use std::cell::Cell;

#[derive(Clone, Copy, PartialEq, Eq)]
struct VisualState {
    theme: Theme,
    dark: bool,
    russian: bool,
}

thread_local! {
    static VISUAL: Cell<VisualState> = const { Cell::new(VisualState { theme: Theme::Solar, dark: true, russian: false }) };
}

pub fn apply(preferences: &Preferences) -> bool {
    let state = VisualState {
        theme: preferences.theme,
        dark: match preferences.appearance {
            Appearance::Dark => true,
            Appearance::Light => false,
            Appearance::System => crate::system::system_dark(),
        },
        russian: match preferences.language {
            Language::Russian => true,
            Language::English => false,
            Language::System => crate::system::system_russian(),
        },
    };
    VISUAL.with(|visual| visual.replace(state) != state)
}

pub fn palette() -> Palette {
    VISUAL.with(|visual| {
        let value = visual.get();
        value.theme.palette(value.dark)
    })
}
pub fn russian() -> bool {
    VISUAL.with(|visual| visual.get().russian)
}
pub fn colorref(rgb: u32) -> u32 {
    ((rgb & 255) << 16) | (rgb & 0xff00) | ((rgb >> 16) & 255)
}

/// Keep the current frame on screen while a visible window rebuilds its children.
pub struct RedrawGuard(windows_sys::Win32::Foundation::HWND);

impl RedrawGuard {
    pub unsafe fn new(window: windows_sys::Win32::Foundation::HWND) -> Self {
        use windows_sys::Win32::UI::WindowsAndMessaging::*;
        if IsWindowVisible(window) != 0 {
            SendMessageW(window, WM_SETREDRAW, 0, 0);
            Self(window)
        } else {
            Self(std::ptr::null_mut())
        }
    }
}

impl Drop for RedrawGuard {
    fn drop(&mut self) {
        use windows_sys::Win32::{Graphics::Gdi::*, UI::WindowsAndMessaging::*};
        unsafe {
            if !self.0.is_null() && IsWindow(self.0) != 0 {
                SendMessageW(self.0, WM_SETREDRAW, 1, 0);
                RedrawWindow(
                    self.0,
                    std::ptr::null(),
                    std::ptr::null_mut(),
                    RDW_INVALIDATE | RDW_ALLCHILDREN | RDW_UPDATENOW | RDW_ERASE,
                );
            }
        }
    }
}

/// Owner-drawn buttons handle their complete themed background in one frame.
pub unsafe fn prepare_button(window: windows_sys::Win32::Foundation::HWND) {
    use windows_sys::Win32::UI::Shell::SetWindowSubclass;
    SetWindowSubclass(window, Some(button_proc), 1, 0);
}

unsafe extern "system" fn button_proc(
    window: windows_sys::Win32::Foundation::HWND,
    message: u32,
    wparam: usize,
    lparam: isize,
    id: usize,
    _: usize,
) -> isize {
    use windows_sys::Win32::UI::{
        Shell::{DefSubclassProc, RemoveWindowSubclass},
        WindowsAndMessaging::*,
    };
    if message == WM_ERASEBKGND {
        return 1;
    }
    if message == WM_NCDESTROY {
        RemoveWindowSubclass(window, Some(button_proc), id);
    }
    DefSubclassProc(window, message, wparam, lparam)
}

pub unsafe fn buffered_button(
    draw: &windows_sys::Win32::UI::Controls::DRAWITEMSTRUCT,
    paint: impl FnOnce(&windows_sys::Win32::UI::Controls::DRAWITEMSTRUCT),
) {
    use windows_sys::Win32::Graphics::Gdi::*;
    let width = draw.rcItem.right - draw.rcItem.left;
    let height = draw.rcItem.bottom - draw.rcItem.top;
    if width <= 0 || height <= 0 {
        return;
    }
    let target = CreateCompatibleDC(draw.hDC);
    if target.is_null() {
        paint(draw);
        return;
    }
    let bitmap = CreateCompatibleBitmap(draw.hDC, width, height);
    if bitmap.is_null() {
        DeleteDC(target);
        paint(draw);
        return;
    }
    let previous = SelectObject(target, bitmap);
    let mut buffer = *draw;
    buffer.hDC = target;
    buffer.rcItem.left = 0;
    buffer.rcItem.top = 0;
    buffer.rcItem.right = width;
    buffer.rcItem.bottom = height;
    // The paint callback always fills the entire control, including its corners.
    paint(&buffer);
    BitBlt(
        draw.hDC,
        draw.rcItem.left,
        draw.rcItem.top,
        width,
        height,
        target,
        0,
        0,
        SRCCOPY,
    );
    SelectObject(target, previous);
    DeleteObject(bitmap);
    DeleteDC(target);
}

/// Paint a smooth, DPI-sized rounded surface into a native control's DC.
pub unsafe fn rounded_box(
    dc: windows_sys::Win32::Graphics::Gdi::HDC,
    bounds: windows_sys::Win32::Foundation::RECT,
    fill: u32,
    border: u32,
    diameter: i32,
) {
    use std::ptr::null_mut;
    use windows_sys::Win32::Graphics::{Gdi::*, GdiPlus::*};
    struct GdiPlus(usize);
    impl Drop for GdiPlus {
        fn drop(&mut self) {
            if self.0 != 0 {
                unsafe { GdiplusShutdown(self.0) }
            }
        }
    }
    thread_local! {
        static GRAPHICS: GdiPlus = unsafe {
            let mut token = 0;
            let input = GdiplusStartupInput {
                GdiplusVersion: 1,
                DebugEventCallback: 0,
                SuppressBackgroundThread: 0,
                SuppressExternalCodecs: 1,
            };
            GdiplusStartup(&mut token, &input, null_mut());
            GdiPlus(token)
        };
    }
    let mut graphics = null_mut();
    let mut path = null_mut();
    let mut brush = null_mut();
    let mut pen = null_mut();
    let width = bounds.right - bounds.left;
    let height = bounds.bottom - bounds.top;
    if width <= 1 || height <= 1 || RectVisible(dc, &bounds) == 0 {
        return;
    }
    let size = diameter.max(1).min(width - 1).min(height - 1) as f32;
    let (left, top, right, bottom) = (
        bounds.left as f32 + 0.5,
        bounds.top as f32 + 0.5,
        bounds.right as f32 - 0.5,
        bounds.bottom as f32 - 0.5,
    );
    let available = GRAPHICS.with(|graphics| graphics.0 != 0);
    if available
        && GdipCreateFromHDC(dc, &mut graphics) == Ok
        && GdipCreatePath(FillModeAlternate, &mut path) == Ok
        && GdipCreateSolidFill(0xff000000 | fill, &mut brush) == Ok
        && GdipCreatePen1(0xff000000 | border, 1.0, UnitPixel, &mut pen) == Ok
    {
        GdipSetSmoothingMode(graphics, SmoothingModeAntiAlias8x8);
        GdipAddPathArc(path, left, top, size, size, 180.0, 90.0);
        GdipAddPathArc(path, right - size, top, size, size, 270.0, 90.0);
        GdipAddPathArc(path, right - size, bottom - size, size, size, 0.0, 90.0);
        GdipAddPathArc(path, left, bottom - size, size, size, 90.0, 90.0);
        GdipClosePathFigure(path);
        GdipFillPath(graphics, brush.cast(), path);
        if fill != border {
            GdipDrawPath(graphics, pen, path);
        }
    } else {
        let fallback = CreateSolidBrush(colorref(fill));
        FillRect(dc, &bounds, fallback);
        DeleteObject(fallback);
    }
    if !pen.is_null() {
        GdipDeletePen(pen);
    }
    if !brush.is_null() {
        GdipDeleteBrush(brush.cast());
    }
    if !path.is_null() {
        GdipDeletePath(path);
    }
    if !graphics.is_null() {
        GdipDeleteGraphics(graphics);
    }
}
pub fn global_modifier_pressed() -> bool {
    use windows_sys::Win32::UI::Input::KeyboardAndMouse::{
        GetKeyState, VK_CONTROL, VK_LWIN, VK_MENU, VK_RWIN,
    };
    [VK_CONTROL, VK_MENU, VK_LWIN, VK_RWIN]
        .into_iter()
        .any(|key| unsafe { GetKeyState(key as i32) < 0 })
}

pub fn tr(text: &str) -> &str {
    if !russian() {
        return text;
    }
    match text {
        "Focus" => "Фокус", "Short break" | "Short Break" => "Короткий перерыв", "Long break" | "Long Break" => "Длинный перерыв",
        "Paused" => "На паузе", "paused" => "пауза", "ready" => "готов", "running" => "идёт",
        "Start" => "Старт", "Pause" => "Пауза", "Resume" => "Продолжить", "Reset" => "Сброс", "Skip" => "Пропустить",
        "Open Luma" => "Открыть Luma", "Quit Luma" => "Выйти из Luma",
        "Project" => "Проект", "No project" => "Без проекта", "New project" => "Новый проект",
        "New project…" => "Новый проект…", "Edit project" => "Изменить проект", "Edit…" => "Изменить…",
        "Archive" => "Архивировать", "Restore" => "Восстановить", "Archived projects" => "Архивные проекты",
        "Manage projects" => "Управление проектами", "Project name" => "Название проекта", "Color" => "Цвет",
        "Save" => "Сохранить", "Cancel" => "Отмена", "Enter a project name." => "Введите название проекта.",
        "The project is no longer available." => "Проект больше недоступен.",
        "Purple" => "Фиолетовый", "Teal" => "Бирюзовый", "Blue" => "Синий", "Orange" => "Оранжевый",
        "Pink" => "Розовый", "Slate" => "Серый",
        "History" => "История", "Luma — History" => "Luma — История", "Focus history" => "История фокуса",
        "Started" => "Начало", "Focus time" => "Время фокуса", "Status" => "Статус",
        "Completed" => "Завершена", "Ended early" => "Прервана", "Load more" => "Загрузить ещё",
        "No recorded focus sessions yet." => "Пока нет сохранённых сессий.",
        "Finished focus sessions will appear here." => "Здесь будут отображаться завершённые и прерванные сессии фокуса.",
        "Could not load history." => "Не удалось загрузить историю.", "Retry" => "Повторить",
        "Retry save" => "Повторить", "Retry saving checkpoint" => "Повторить сохранение",
        "Luma — Retry saving the timer checkpoint" => "Luma — повторите сохранение",
        "Analytics" => "Аналитика", "Luma — Analytics" => "Luma — Аналитика",
        "PROJECTS" => "ПРОЕКТЫ", "All projects" => "Все проекты", "Day" => "День", "Week" => "Неделя",
        "Month" => "Месяц", "Year" => "Год", "Today" => "Сегодня", "Sessions" => "Сессии",
        "Average session" => "В среднем за сессию", "Daily average" => "В среднем за день",
        "Focus over time" => "Время фокуса", "By project" => "По проектам",
        "No focus time in this period" => "Нет активности за период", "No focus time" => "Нет активности",
        "Activity" => "Активность", "Less" => "Меньше", "More" => "Больше",
        "Could not load analytics." => "Не удалось загрузить аналитику.",
        "Jan" => "янв.", "Feb" => "фев.", "Mar" => "март", "Apr" => "апр.", "May" => "май", "Jun" => "июнь",
        "Jul" => "июль", "Aug" => "авг.", "Sep" => "сент.", "Oct" => "окт.", "Nov" => "нояб.", "Dec" => "дек.",
        "Mon" => "Пн", "Tue" => "Вт", "Wed" => "Ср", "Thu" => "Чт", "Fri" => "Пт", "Sat" => "Сб", "Sun" => "Вс",
        "Settings" => "Настройки", "Luma — Settings" => "Luma — Настройки",
        "General" => "Общие", "Timer" => "Таймер", "Notifications" => "Уведомления", "Shortcuts" => "Горячие клавиши",
        "Appearance" => "Оформление", "Theme" => "Тема", "Appearance mode" => "Режим оформления",
        "System" => "Системный", "Light" => "Светлый", "Dark" => "Тёмный", "Language" => "Язык",
        "Launch at login" => "Запуск при входе", "Startup" => "Автозапуск", "Enabled" => "Включено", "Disabled" => "Выключено",
        "Unavailable" => "Недоступно", "Registered" => "Зарегистрирован", "Executable moved" => "Файл перемещён", "Intervals" => "Интервалы", "Minutes" => "мин.",
        "Cycle" => "Цикл", "Focus sessions before long break" => "Фокус-сессий до длинного перерыва",
        "Apply intervals" => "Применить интервалы", "Restore defaults" => "Сбросить настройки",
        "Changes apply to the next ready interval. The current session keeps its duration." =>
            "Изменения вступят в силу для следующего интервала. Текущая сессия сохраняет длительность.",
        "Show completion notifications" => "Показывать уведомления о завершении",
        "Focus completed" => "Фокус завершён", "Break completed" => "Перерыв завершён",
        "Windows notification settings apply." => "Действуют системные настройки уведомлений Windows.",
        "Send test notification" => "Тестовое уведомление", "Completion sounds" => "Звуки завершения",
        "Play completion sound" => "Воспроизводить звук завершения",
        "Sound is independent of notification banners." => "Звук работает независимо от уведомлений.",
        "Test focus sound" => "Проверить звук фокуса", "Test break sound" => "Проверить звук перерыва",
        "Start / Pause" => "Старт / Пауза", "Reset timer" => "Сброс таймера", "Next interval" => "Следующий интервал",
        "Open timer" => "Открыть таймер", "Open analytics" => "Открыть аналитику", "Open settings" => "Открыть настройки",
        "Record" => "Записать", "Clear" => "Очистить", "Not assigned" => "Не задано", "Press shortcut…" => "Нажмите сочетание…",
        "Use Ctrl, Alt or Win with a key; Esc cancels recording." => "Ctrl, Alt или Win + клавиша; Esc отменяет запись.",
        "This shortcut is already assigned." => "Это сочетание уже назначено.",
        "This shortcut is unavailable in Windows." => "Это сочетание занято в Windows.",
        "Choose a shortcut with Ctrl, Alt or Win." => "Выберите сочетание с Ctrl, Alt или Win.",
        "Enter 1–180 minutes and 1–20 sessions." => "Введите 1–180 минут и 1–20 сессий.",
        "Luma opens in the notification area at login." => "При входе в систему Luma запускается в трее.",
        "Test notification sent." => "Тестовое уведомление отправлено.",
        "Could not send notification." => "Не удалось отправить уведомление.",
        "Could not play system sound." => "Не удалось воспроизвести системный звук.",
        "Time for a break." => "Время отдохнуть.", "Ready for another focus session." => "Можно начать следующую фокус-сессию.",
        "Luma test" => "Тест Luma", "Notifications are working." => "Уведомления работают.",
        "Luma could not initialize Direct2D." => "Не удалось запустить Direct2D.",
        "Luma could not initialize Crystal graphics." => "Не удалось запустить графику Crystal.",
        "of" => "из", "min" => "мин", "h" => "ч", "m" => "м", "s" => "с",
        _ => text,
    }
}

pub fn duration_text(duration: f64) -> String {
    let seconds = duration.max(0.0) as u64;
    if seconds == 0 && duration > 0.0 {
        return format!("<1 {}", tr("s"));
    }
    if seconds >= 3600 {
        format!(
            "{} {} {} {}",
            seconds / 3600,
            tr("h"),
            seconds % 3600 / 60,
            tr("min")
        )
    } else if seconds >= 60 {
        format!(
            "{} {} {} {}",
            seconds / 60,
            tr("min"),
            seconds % 60,
            tr("s")
        )
    } else {
        format!("{} {}", seconds, tr("s"))
    }
}

pub fn short_date(date: NaiveDate) -> String {
    if russian() {
        format!("{} {}", date.day(), tr(MONTHS[date.month0() as usize]))
    } else {
        date.format("%b %-d").to_string()
    }
}

pub fn range_label(selection: Selection) -> String {
    if !russian() {
        return selection.period.range_label(selection.anchor);
    }
    let Some(span) = selection.period.dates(selection.anchor) else {
        return "—".to_owned();
    };
    const MONTH_NAMES: [&str; 12] = [
        "Январь",
        "Февраль",
        "Март",
        "Апрель",
        "Май",
        "Июнь",
        "Июль",
        "Август",
        "Сентябрь",
        "Октябрь",
        "Ноябрь",
        "Декабрь",
    ];
    match selection.period {
        Period::Day => format!("{}, {}", short_date(span.start), span.start.year()),
        Period::Month => format!(
            "{} {}",
            MONTH_NAMES[span.start.month0() as usize],
            span.start.year()
        ),
        Period::Year => span.start.year().to_string(),
        Period::Week => {
            let last = span.end.pred_opt().unwrap_or(span.start);
            if span.start.year() != last.year() {
                format!(
                    "{} {} – {} {}",
                    short_date(span.start),
                    span.start.year(),
                    short_date(last),
                    last.year()
                )
            } else {
                format!(
                    "{} – {}, {}",
                    short_date(span.start),
                    short_date(last),
                    last.year()
                )
            }
        }
    }
}

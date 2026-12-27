use crate::tray::Action;
use crate::ui::{self, tr};
use luma_windows::preferences::Palette;
use luma_windows::sessions::Project;
use luma_windows::timer::{Phase, RunState, Snapshot};
use std::cell::RefCell;
use windows::core::{w, Result};
use windows::Foundation::Numerics::Matrix3x2;
use windows::Win32::Foundation::HWND;
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::DirectWrite::*;

pub const CONTROLS: [Action; 11] = [
    Action::Select(Phase::Focus),
    Action::Select(Phase::ShortBreak),
    Action::Select(Phase::LongBreak),
    Action::Reset,
    Action::Toggle,
    Action::Skip,
    Action::Projects,
    Action::History,
    Action::Retry,
    Action::Analytics,
    Action::Settings,
];

#[derive(Clone, Copy)]
pub struct Layout {
    pub width: f32,
    pub height: f32,
    pub phase_group: D2D_RECT_F,
    pub controls: [D2D_RECT_F; 11],
}

impl Layout {
    pub fn new(width: f32, height: f32) -> Self {
        let center = width * 0.5;
        let phase_width = (width - 60.0).min(if ui::russian() { 390.0 } else { 286.0 });
        let phase_y = height * 0.196;
        let phase_group = rect(center - phase_width * 0.5, phase_y, phase_width, 24.0);
        let segment = phase_width / 3.0;
        let button_y = height * 0.715;
        Self {
            width,
            height,
            phase_group,
            controls: [
                rect(phase_group.left, phase_y, segment, 24.0),
                rect(phase_group.left + segment, phase_y, segment, 24.0),
                rect(phase_group.left + 2.0 * segment, phase_y, segment, 24.0),
                rect(center - 101.0, button_y + 3.0, 47.0, 38.0),
                rect(center - 43.0, button_y, 86.0, 44.0),
                rect(center + 54.0, button_y + 3.0, 47.0, 38.0),
                rect(center - 106.0, height * 0.637, 212.0, 28.0),
                rect(width - 86.0, 3.0, 31.0, 29.0),
                rect(16.0, 3.0, 108.0, 29.0),
                rect(width - 125.0, 3.0, 31.0, 29.0),
                rect(width - 47.0, 3.0, 31.0, 29.0),
            ],
        }
    }

    pub fn control_at(self, x: f32, y: f32, snapshot: Snapshot, pending: bool) -> Option<usize> {
        self.controls
            .iter()
            .enumerate()
            .find_map(|(index, bounds)| {
                (enabled(index, snapshot, pending)
                    && x >= bounds.left
                    && x <= bounds.right
                    && y >= bounds.top
                    && y <= bounds.bottom)
                    .then_some(index)
            })
    }
}

pub fn enabled(index: usize, snapshot: Snapshot, pending: bool) -> bool {
    match index {
        0..=2 => !pending && snapshot.state == RunState::Ready,
        3..=5 => !pending,
        6..=7 | 9..=10 => true,
        8 => pending,
        _ => false,
    }
}

pub(crate) fn rect(x: f32, y: f32, width: f32, height: f32) -> D2D_RECT_F {
    D2D_RECT_F {
        left: x,
        top: y,
        right: x + width,
        bottom: y + height,
    }
}

pub(crate) fn color(rgb: u32, opacity: f32) -> D2D1_COLOR_F {
    D2D1_COLOR_F {
        r: ((rgb >> 16) & 255) as f32 / 255.0,
        g: ((rgb >> 8) & 255) as f32 / 255.0,
        b: (rgb & 255) as f32 / 255.0,
        a: opacity,
    }
}

pub(crate) fn point(x: f32, y: f32) -> D2D_POINT_2F {
    D2D_POINT_2F { x, y }
}

pub(crate) fn rounded(bounds: D2D_RECT_F, radius: f32) -> D2D1_ROUNDED_RECT {
    D2D1_ROUNDED_RECT {
        rect: bounds,
        radiusX: radius,
        radiusY: radius,
    }
}

fn translate(x: f32, y: f32) -> Matrix3x2 {
    Matrix3x2 {
        M11: 1.0,
        M22: 1.0,
        M31: x,
        M32: y,
        ..Default::default()
    }
}

fn center(bounds: D2D_RECT_F) -> D2D_POINT_2F {
    point(
        (bounds.left + bounds.right) * 0.5,
        (bounds.top + bounds.bottom) * 0.5,
    )
}

struct Icons {
    mark: ID2D1PathGeometry,
    play: ID2D1PathGeometry,
    reset: ID2D1PathGeometry,
}

impl Icons {
    unsafe fn new(factory: &ID2D1Factory) -> Result<Self> {
        let mark = factory.CreatePathGeometry()?;
        let sink = mark.Open()?;
        sink.BeginFigure(point(7.5, 0.75), D2D1_FIGURE_BEGIN_FILLED);
        for (control, end) in [
            (point(8.7, 6.0), point(14.25, 7.5)),
            (point(8.7, 9.0), point(7.5, 14.25)),
            (point(6.3, 9.0), point(0.75, 7.5)),
            (point(6.3, 6.0), point(7.5, 0.75)),
        ] {
            sink.AddQuadraticBezier(&D2D1_QUADRATIC_BEZIER_SEGMENT {
                point1: control,
                point2: end,
            });
        }
        sink.EndFigure(D2D1_FIGURE_END_CLOSED);
        sink.Close()?;

        let play = factory.CreatePathGeometry()?;
        let sink = play.Open()?;
        sink.BeginFigure(point(-4.5, -6.5), D2D1_FIGURE_BEGIN_FILLED);
        sink.AddLine(point(6.0, 0.0));
        sink.AddLine(point(-4.5, 6.5));
        sink.EndFigure(D2D1_FIGURE_END_CLOSED);
        sink.Close()?;

        let reset = factory.CreatePathGeometry()?;
        let sink = reset.Open()?;
        sink.BeginFigure(point(-6.0, 1.0), D2D1_FIGURE_BEGIN_HOLLOW);
        sink.AddArc(&D2D1_ARC_SEGMENT {
            point: point(-2.0, -6.8),
            size: D2D_SIZE_F {
                width: 7.0,
                height: 7.0,
            },
            rotationAngle: 0.0,
            sweepDirection: D2D1_SWEEP_DIRECTION_COUNTER_CLOCKWISE,
            arcSize: D2D1_ARC_SIZE_LARGE,
        });
        sink.EndFigure(D2D1_FIGURE_END_OPEN);
        sink.BeginFigure(point(0.8, -9.0), D2D1_FIGURE_BEGIN_HOLLOW);
        sink.AddLine(point(-2.8, -6.8));
        sink.AddLine(point(0.5, -3.2));
        sink.EndFigure(D2D1_FIGURE_END_OPEN);
        sink.Close()?;
        Ok(Self { mark, play, reset })
    }
}

struct Background {
    linear: ID2D1LinearGradientBrush,
    glow: ID2D1RadialGradientBrush,
}

impl Background {
    unsafe fn new(target: &ID2D1HwndRenderTarget, colors: [u32; 2], accent: u32) -> Result<Self> {
        let stops = target.CreateGradientStopCollection(
            &[
                D2D1_GRADIENT_STOP {
                    position: 0.0,
                    color: color(colors[0], 1.0),
                },
                D2D1_GRADIENT_STOP {
                    position: 1.0,
                    color: color(colors[1], 1.0),
                },
            ],
            D2D1_GAMMA_2_2,
            D2D1_EXTEND_MODE_CLAMP,
        )?;
        let linear = target.CreateLinearGradientBrush(
            &D2D1_LINEAR_GRADIENT_BRUSH_PROPERTIES {
                startPoint: point(0.0, 0.0),
                endPoint: point(510.0, 390.0),
            },
            None,
            &stops,
        )?;
        let glow_stops = target.CreateGradientStopCollection(
            &[
                D2D1_GRADIENT_STOP {
                    position: 0.0,
                    color: color(accent, 0.12),
                },
                D2D1_GRADIENT_STOP {
                    position: 1.0,
                    color: color(accent, 0.0),
                },
            ],
            D2D1_GAMMA_2_2,
            D2D1_EXTEND_MODE_CLAMP,
        )?;
        let glow = target.CreateRadialGradientBrush(
            &D2D1_RADIAL_GRADIENT_BRUSH_PROPERTIES {
                center: point(0.0, 0.0),
                gradientOriginOffset: point(0.0, 0.0),
                radiusX: 420.0,
                radiusY: 420.0,
            },
            None,
            &glow_stops,
        )?;
        Ok(Self { linear, glow })
    }
}

struct ProjectLabel {
    name: String,
    layout: IDWriteTextLayout,
    width: f32,
}

pub struct Renderer {
    palette: Palette,
    target: ID2D1HwndRenderTarget,
    brush: ID2D1SolidColorBrush,
    focus: Background,
    rest: Background,
    readout: IDWriteTextFormat,
    body: IDWriteTextFormat,
    caption: IDWriteTextFormat,
    brand: IDWriteTextFormat,
    project_name: IDWriteTextFormat,
    write: IDWriteFactory,
    project_label: RefCell<Option<ProjectLabel>>,
    icons: Icons,
}

pub(crate) unsafe fn format(
    factory: &IDWriteFactory,
    family: windows::core::PCWSTR,
    size: f32,
    weight: DWRITE_FONT_WEIGHT,
) -> Result<IDWriteTextFormat> {
    let format = factory.CreateTextFormat(
        family,
        None,
        weight,
        DWRITE_FONT_STYLE_NORMAL,
        DWRITE_FONT_STRETCH_NORMAL,
        size,
        if ui::russian() {
            w!("ru-RU")
        } else {
            w!("en-US")
        },
    )?;
    format.SetTextAlignment(DWRITE_TEXT_ALIGNMENT_CENTER)?;
    format.SetParagraphAlignment(DWRITE_PARAGRAPH_ALIGNMENT_CENTER)?;
    format.SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP)?;
    Ok(format)
}

impl Renderer {
    pub unsafe fn new(hwnd: HWND, width: u32, height: u32, dpi: f32) -> Result<Self> {
        let factory: ID2D1Factory = D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, None)?;
        let target = factory.CreateHwndRenderTarget(
            &D2D1_RENDER_TARGET_PROPERTIES {
                dpiX: dpi,
                dpiY: dpi,
                ..Default::default()
            },
            &D2D1_HWND_RENDER_TARGET_PROPERTIES {
                hwnd,
                pixelSize: D2D_SIZE_U { width, height },
                presentOptions: D2D1_PRESENT_OPTIONS_NONE,
            },
        )?;
        let palette = ui::palette();
        let brush = target.CreateSolidColorBrush(&color(palette.ink, 1.0), None)?;
        let focus = Background::new(&target, palette.timer_focus, palette.focus)?;
        let rest = Background::new(&target, palette.timer_break, palette.rest)?;
        let write: IDWriteFactory = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED)?;
        let icons = Icons::new(&factory)?;
        let project_name = format(&write, w!("Segoe UI"), 13.0, DWRITE_FONT_WEIGHT_SEMI_BOLD)?;
        project_name.SetTextAlignment(DWRITE_TEXT_ALIGNMENT_LEADING)?;
        let ellipsis = write.CreateEllipsisTrimmingSign(&project_name)?;
        project_name.SetTrimming(
            &DWRITE_TRIMMING {
                granularity: DWRITE_TRIMMING_GRANULARITY_CHARACTER,
                delimiter: 0,
                delimiterCount: 0,
            },
            &ellipsis,
        )?;
        Ok(Self {
            palette,
            target,
            brush,
            focus,
            rest,
            readout: format(&write, w!("Segoe UI"), 108.0, DWRITE_FONT_WEIGHT_LIGHT)?,
            body: format(&write, w!("Segoe UI"), 14.0, DWRITE_FONT_WEIGHT_SEMI_BOLD)?,
            caption: format(&write, w!("Segoe UI"), 12.0, DWRITE_FONT_WEIGHT_SEMI_BOLD)?,
            brand: format(&write, w!("Segoe UI"), 12.0, DWRITE_FONT_WEIGHT_SEMI_BOLD)?,
            project_name,
            write,
            project_label: RefCell::new(None),
            icons,
        })
    }

    pub unsafe fn resize(&self, width: u32, height: u32, dpi: f32) -> Result<()> {
        let current = self.target.GetPixelSize();
        if current.width != width || current.height != height {
            self.target.Resize(&D2D_SIZE_U { width, height })?;
        }
        self.target.SetDpi(dpi, dpi);
        Ok(())
    }

    unsafe fn fill(&self, bounds: D2D_RECT_F, radius: f32, rgb: u32, opacity: f32) {
        self.brush.SetColor(&color(rgb, opacity));
        self.target
            .FillRoundedRectangle(&rounded(bounds, radius), &self.brush);
    }

    unsafe fn text(
        &self,
        text: &str,
        format: &IDWriteTextFormat,
        bounds: D2D_RECT_F,
        rgb: u32,
        opacity: f32,
    ) {
        self.brush.SetColor(&color(rgb, opacity));
        let units: Vec<u16> = text.encode_utf16().collect();
        self.target.DrawText(
            &units,
            format,
            &bounds,
            &self.brush,
            D2D1_DRAW_TEXT_OPTIONS_CLIP,
            DWRITE_MEASURING_MODE_NATURAL,
        );
    }

    unsafe fn navigation_icon(&self, index: usize, center: D2D_POINT_2F) {
        self.target.SetTransform(&translate(center.x, center.y));
        self.brush.SetColor(&color(self.palette.ink, 1.0));
        match index {
            9 => {
                for (x, height) in [(-7.0, 7.0), (-3.0, 12.0), (1.0, 9.0), (5.0, 5.0)] {
                    self.fill(
                        rect(x, 5.0 - height, 2.6, height),
                        0.6,
                        self.palette.ink,
                        1.0,
                    );
                }
                self.target
                    .DrawLine(point(-8.0, 6.5), point(8.0, 6.5), &self.brush, 1.4, None);
            }
            7 => {
                self.target.DrawEllipse(
                    &D2D1_ELLIPSE {
                        point: point(1.0, 0.0),
                        radiusX: 6.4,
                        radiusY: 6.4,
                    },
                    &self.brush,
                    1.4,
                    None,
                );
                self.target
                    .DrawLine(point(1.0, -4.0), point(1.0, 0.0), &self.brush, 1.5, None);
                self.target
                    .DrawLine(point(1.0, 0.0), point(3.7, 2.0), &self.brush, 1.5, None);
                self.target
                    .DrawLine(point(-8.0, -1.0), point(-5.4, 2.0), &self.brush, 1.5, None);
                self.target
                    .DrawLine(point(-5.4, 2.0), point(-2.7, -1.0), &self.brush, 1.5, None);
            }
            10 => {
                self.target.DrawEllipse(
                    &D2D1_ELLIPSE {
                        point: point(0.0, 0.0),
                        radiusX: 5.4,
                        radiusY: 5.4,
                    },
                    &self.brush,
                    1.6,
                    None,
                );
                self.target.DrawEllipse(
                    &D2D1_ELLIPSE {
                        point: point(0.0, 0.0),
                        radiusX: 2.3,
                        radiusY: 2.3,
                    },
                    &self.brush,
                    1.4,
                    None,
                );
                for tooth in 0..8 {
                    let angle = tooth as f32 * std::f32::consts::FRAC_PI_4;
                    let (y, x) = angle.sin_cos();
                    self.target.DrawLine(
                        point(x * 5.3, y * 5.3),
                        point(x * 7.4, y * 7.4),
                        &self.brush,
                        2.4,
                        None,
                    );
                }
            }
            _ => {}
        }
        self.target.SetTransform(&translate(0.0, 0.0));
    }

    unsafe fn draw_project(
        &self,
        bounds: D2D_RECT_F,
        name: &str,
        accent: u32,
        unlocked: bool,
        hovered: bool,
    ) {
        let mut cached = self.project_label.borrow_mut();
        if cached.as_ref().is_none_or(|label| label.name != name) {
            let units: Vec<u16> = name.encode_utf16().collect();
            *cached = self
                .write
                .CreateTextLayout(&units, &self.project_name, 180.0, 28.0)
                .ok()
                .and_then(|layout| {
                    let mut metrics = DWRITE_TEXT_METRICS::default();
                    layout.GetMetrics(&mut metrics).ok()?;
                    Some(ProjectLabel {
                        name: name.to_owned(),
                        layout,
                        width: metrics.width.min(180.0),
                    })
                });
        }
        let Some(label) = cached.as_ref() else {
            return;
        };
        let middle = self::center(bounds);
        let left = middle.x - (label.width + 17.0) * 0.5;
        if hovered {
            self.fill(
                rect(left - 7.0, bounds.top, label.width + 31.0, 28.0),
                14.0,
                self.palette.ink,
                0.13,
            );
        }
        self.brush
            .SetColor(&color(accent, if unlocked { 1.0 } else { 0.75 }));
        self.target.DrawLine(
            point(left, middle.y - 2.0),
            point(left + 5.0, middle.y + 3.0),
            &self.brush,
            1.4,
            None,
        );
        self.target.DrawLine(
            point(left + 5.0, middle.y + 3.0),
            point(left + 10.0, middle.y - 2.0),
            &self.brush,
            1.4,
            None,
        );
        self.target.DrawTextLayout(
            point(left + 17.0, bounds.top),
            &label.layout,
            &self.brush,
            D2D1_DRAW_TEXT_OPTIONS_CLIP,
        );
    }

    pub unsafe fn draw(
        &self,
        layout: Layout,
        snapshot: Snapshot,
        hovered: Option<usize>,
        pressed: Option<usize>,
        focused: Option<usize>,
        project: Option<&Project>,
        project_locked: bool,
        pending: bool,
    ) -> Result<()> {
        let center = layout.width * 0.5;
        let accent = self.palette.accent(snapshot.phase);
        let background = if snapshot.phase == Phase::Focus {
            &self.focus
        } else {
            &self.rest
        };
        let full = rect(0.0, 0.0, layout.width, layout.height);
        self.target.BeginDraw();
        background
            .linear
            .SetEndPoint(point(layout.width, layout.height));
        self.target.FillRectangle(&full, &background.linear);
        self.target.FillRectangle(&full, &background.glow);

        self.brush.SetColor(&color(accent, 1.0));
        self.target.SetTransform(&translate(center - 26.0, 10.0));
        self.target
            .FillGeometry(&self.icons.mark, &self.brush, None);
        self.target.FillEllipse(
            &D2D1_ELLIPSE {
                point: point(11.7, 3.3),
                radiusX: 0.75,
                radiusY: 0.75,
            },
            &self.brush,
        );
        self.target.SetTransform(&translate(0.0, 0.0));
        self.text(
            "Luma",
            &self.brand,
            rect(center - 6.0, 4.0, 32.0, 27.0),
            self.palette.ink,
            1.0,
        );
        for (index, label) in [(9, "Analytics"), (7, "History"), (10, "Settings")] {
            let bounds = layout.controls[index];
            let opacity = if pressed == Some(index) {
                0.26
            } else if hovered == Some(index) {
                0.20
            } else {
                0.13
            };
            self.fill(bounds, 15.0, self.palette.ink, opacity);
            self.brush.SetColor(&color(self.palette.border, 0.72));
            self.target
                .DrawRoundedRectangle(&rounded(bounds, 15.0), &self.brush, 0.7, None);
            self.navigation_icon(index, self::center(bounds));
            if hovered == Some(index) || focused == Some(index) {
                let tooltip = rect(
                    (self::center(bounds).x - 55.0).min(layout.width - 112.0),
                    36.0,
                    108.0,
                    21.0,
                );
                self.fill(tooltip, 5.0, self.palette.surface, 0.96);
                self.text(tr(label), &self.caption, tooltip, self.palette.ink, 1.0);
            }
        }
        if pending {
            self.fill(layout.controls[8], 14.0, self.palette.focus, 0.18);
            self.text(
                tr("Retry save"),
                &self.caption,
                layout.controls[8],
                self.palette.focus,
                1.0,
            );
        }

        self.fill(layout.phase_group, 7.0, self.palette.ink, 0.10);
        let phases = [Phase::Focus, Phase::ShortBreak, Phase::LongBreak];
        for (index, phase) in phases.into_iter().enumerate() {
            let bounds = layout.controls[index];
            let available = enabled(index, snapshot, pending);
            let selected = snapshot.phase == phase;
            if selected {
                self.fill(bounds, 6.0, accent, if available { 1.0 } else { 0.76 });
            } else if hovered == Some(index) && available {
                self.fill(
                    bounds,
                    6.0,
                    self.palette.ink,
                    if pressed == Some(index) { 0.26 } else { 0.14 },
                );
            }
            self.text(
                tr(phase.label()),
                &self.body,
                bounds,
                if selected {
                    self.palette.control_ink()
                } else {
                    self.palette.ink
                },
                if selected || available { 0.94 } else { 0.40 },
            );
        }

        self.text(
            &snapshot.time_text(),
            &self.readout,
            rect(12.0, layout.height * 0.28, layout.width - 24.0, 133.0),
            self.palette.ink,
            1.0,
        );
        let caption = if snapshot.state == RunState::Paused {
            tr("Paused").to_owned()
        } else {
            format!("{} {}", snapshot.duration.as_secs() / 60, tr("min"))
        };
        self.text(
            &caption,
            &self.caption,
            rect(0.0, layout.height * 0.58, layout.width, 22.0),
            self.palette.ink,
            0.58,
        );

        let picker = layout.controls[6];
        let name = project.map_or(tr("No project"), |project| project.name.as_str());
        self.draw_project(picker, name, accent, !project_locked, hovered == Some(6));

        for index in 3..6 {
            let bounds = layout.controls[index];
            let opacity = match (hovered == Some(index), pressed == Some(index)) {
                (_, true) => 0.26,
                (true, false) => 0.19,
                _ => 0.10,
            };
            if index == 4 {
                self.fill(
                    bounds,
                    24.0,
                    accent,
                    if pending {
                        0.35
                    } else if pressed == Some(index) {
                        0.78
                    } else {
                        1.0
                    },
                );
            } else {
                self.fill(bounds, 20.0, self.palette.ink, opacity);
                self.brush.SetColor(&color(self.palette.border, 0.55));
                self.target
                    .DrawRoundedRectangle(&rounded(bounds, 20.0), &self.brush, 0.8, None);
            }
        }
        let reset = self::center(layout.controls[3]);
        let toggle = self::center(layout.controls[4]);
        let skip = self::center(layout.controls[5]);
        self.brush.SetColor(&color(self.palette.ink, 1.0));
        self.target.SetTransform(&translate(reset.x, reset.y));
        self.target
            .DrawGeometry(&self.icons.reset, &self.brush, 2.0, None);
        self.target.SetTransform(&translate(skip.x - 3.0, skip.y));
        self.target
            .FillGeometry(&self.icons.play, &self.brush, None);
        self.fill(rect(6.0, -6.5, 2.8, 13.0), 0.8, self.palette.ink, 1.0);
        self.target.SetTransform(&translate(toggle.x, toggle.y));
        if snapshot.state == RunState::Running {
            self.fill(
                rect(-4.6, -6.0, 3.2, 12.0),
                1.0,
                self.palette.control_ink(),
                1.0,
            );
            self.fill(
                rect(1.4, -6.0, 3.2, 12.0),
                1.0,
                self.palette.control_ink(),
                1.0,
            );
        } else {
            self.brush.SetColor(&color(self.palette.control_ink(), 1.0));
            self.target
                .FillGeometry(&self.icons.play, &self.brush, None);
        }
        self.target.SetTransform(&translate(0.0, 0.0));

        if let Some(index) = focused.filter(|index| enabled(*index, snapshot, pending)) {
            self.brush.SetColor(&color(accent, 0.92));
            self.target.DrawRoundedRectangle(
                &rounded(layout.controls[index], if index < 3 { 7.0 } else { 22.0 }),
                &self.brush,
                1.5,
                None,
            );
        }

        let bottom = layout.height - 23.0;
        let indicator_width = if snapshot.sessions_per_cycle <= 8 {
            snapshot.sessions_per_cycle as f32 * 13.0
        } else {
            66.0
        };
        let cycle_width = indicator_width + 48.0;
        let progress_width = (layout.width - cycle_width - 63.0).max(1.0);
        self.fill(
            rect(24.0, bottom, progress_width, 5.0),
            2.5,
            self.palette.ink,
            0.15,
        );
        let progress = (1.0 - snapshot.remaining.as_secs_f32() / snapshot.duration.as_secs_f32())
            .clamp(0.0, 1.0);
        if progress > 0.0 {
            self.fill(
                rect(24.0, bottom, progress_width * progress, 5.0),
                2.5,
                accent,
                1.0,
            );
        }
        let cycle_x = layout.width - cycle_width - 21.0;
        if snapshot.sessions_per_cycle <= 8 {
            for index in 0..snapshot.sessions_per_cycle {
                let center = point(cycle_x + 6.0 + index as f32 * 13.0, bottom + 2.5);
                let (rgb, opacity) = if index < snapshot.completed_focus_sessions {
                    (accent, 1.0)
                } else {
                    (self.palette.ink, 0.25)
                };
                self.brush.SetColor(&color(rgb, opacity));
                self.target.FillEllipse(
                    &D2D1_ELLIPSE {
                        point: center,
                        radiusX: 3.5,
                        radiusY: 3.5,
                    },
                    &self.brush,
                );
            }
        } else {
            self.fill(
                rect(cycle_x, bottom, indicator_width, 5.0),
                2.5,
                self.palette.ink,
                0.25,
            );
            let completed =
                snapshot.completed_focus_sessions as f32 / snapshot.sessions_per_cycle as f32;
            if completed > 0.0 {
                self.fill(
                    rect(cycle_x, bottom, indicator_width * completed, 5.0),
                    2.5,
                    accent,
                    1.0,
                );
            }
        }
        self.text(
            &format!(
                "{} {} {}",
                snapshot.completed_focus_sessions,
                tr("of"),
                snapshot.sessions_per_cycle
            ),
            &self.caption,
            rect(layout.width - 61.0, bottom - 9.0, 48.0, 23.0),
            self.palette.ink,
            0.62,
        );
        self.target.EndDraw(None, None)
    }
}

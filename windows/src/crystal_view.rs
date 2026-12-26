use crate::renderer::{color, format, point, rect, rounded};
use crate::ui::{self, duration_text, tr};
use chrono::{Datelike, NaiveDate};
use luma_windows::analytics::{Filter, Heatmap, Period, Report, Selection, MONTHS, WEEKDAYS};
use luma_windows::preferences::Palette;
use luma_windows::sessions::Project;
use windows::core::{w, Result};
use windows::Win32::Foundation::HWND;
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::DirectWrite::*;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Hit {
    Period(Period),
    Previous,
    Next,
    Today,
    Filter(Filter),
    Bucket(usize),
    Day(usize),
    Retry,
}

pub struct DashboardData {
    pub selection: Selection,
    pub today: NaiveDate,
    pub filter: Filter,
    pub projects: Vec<Project>,
    pub report: Option<Report>,
    pub failed: bool,
    pub hover: Option<Hit>,
    pub sidebar_offset: usize,
    pub breakdown_offset: usize,
}

impl DashboardData {
    pub fn new(today: NaiveDate) -> Self {
        Self {
            selection: Selection::new(today),
            today,
            filter: Filter::All,
            projects: Vec::new(),
            report: None,
            failed: false,
            hover: None,
            sidebar_offset: 0,
            breakdown_offset: 0,
        }
    }

    fn filter_at(&self, index: usize) -> Option<Filter> {
        match index {
            0 => Some(Filter::All),
            1 => Some(Filter::Unassigned),
            _ => self
                .projects
                .get(index - 2)
                .map(|project| Filter::Project(project.id)),
        }
    }

    fn title(&self) -> &str {
        match self.filter {
            Filter::All => tr("Analytics"),
            Filter::Unassigned => tr("No project"),
            Filter::Project(id) => self
                .projects
                .iter()
                .find(|project| project.id == id)
                .map_or(tr("Analytics"), |project| project.name.as_str()),
        }
    }

    fn can_next(&self) -> bool {
        self.selection
            .period
            .dates(self.selection.anchor)
            .is_some_and(|span| span.end <= self.today)
    }
}

#[derive(Clone, Copy)]
pub struct Layout {
    height: f32,
    sidebar: D2D_RECT_F,
    content: D2D_RECT_F,
    periods: [D2D_RECT_F; 4],
    period_group: D2D_RECT_F,
    previous: D2D_RECT_F,
    next: D2D_RECT_F,
    today: D2D_RECT_F,
    date_label: D2D_RECT_F,
    metrics: [D2D_RECT_F; 3],
    chart: D2D_RECT_F,
    plot: D2D_RECT_F,
    breakdown: D2D_RECT_F,
    heatmap: D2D_RECT_F,
    retry: D2D_RECT_F,
}

fn width(bounds: D2D_RECT_F) -> f32 {
    bounds.right - bounds.left
}
fn height(bounds: D2D_RECT_F) -> f32 {
    bounds.bottom - bounds.top
}
fn contains(bounds: D2D_RECT_F, x: f32, y: f32) -> bool {
    x >= bounds.left && x < bounds.right && y >= bounds.top && y < bounds.bottom
}

impl Layout {
    pub fn new(client_width: f32, client_height: f32) -> Self {
        let height = client_height;
        let sidebar = rect(0.0, 0.0, 155.0, height);
        let content = rect(
            175.0,
            20.0,
            (client_width - 195.0).max(600.0),
            height - 40.0,
        );
        let period_group = rect(content.right - 264.0, 22.0, 264.0, 28.0);
        let periods = std::array::from_fn(|index| {
            rect(period_group.left + 66.0 * index as f32, 22.0, 66.0, 28.0)
        });
        let previous = rect(content.left, 61.0, 36.0, 26.0);
        let date_label = rect(content.left + 45.0, 61.0, 208.0, 26.0);
        let next = rect(content.left + 258.0, 61.0, 36.0, 26.0);
        let today = rect(content.right - 58.0, 61.0, 58.0, 26.0);
        let metric_width = (content.right - content.left - 20.0) / 3.0;
        let metrics = std::array::from_fn(|index| {
            rect(
                content.left + (metric_width + 10.0) * index as f32,
                106.0,
                metric_width,
                80.0,
            )
        });
        let heatmap_height = 175.0;
        let heatmap = rect(
            content.left,
            (content.bottom - heatmap_height).max(370.0),
            content.right - content.left,
            heatmap_height,
        );
        let chart_y = 202.0;
        let chart_height = (heatmap.top - chart_y - 15.0).max(151.0);
        let breakdown_width = 218.0;
        let chart = rect(
            content.left,
            chart_y,
            content.right - content.left - breakdown_width - 12.0,
            chart_height,
        );
        let plot = rect(
            chart.left + 46.0,
            chart.top + 42.0,
            width(chart) - 62.0,
            chart.bottom - chart.top - 73.0,
        );
        let breakdown = rect(chart.right + 12.0, chart_y, breakdown_width, chart_height);
        let retry = rect(content.left + 18.0, 160.0, 90.0, 30.0);
        Self {
            height,
            sidebar,
            content,
            periods,
            period_group,
            previous,
            next,
            today,
            date_label,
            metrics,
            chart,
            plot,
            breakdown,
            heatmap,
            retry,
        }
    }

    pub fn sidebar_visible(self) -> usize {
        ((self.height - 54.0) / 34.0).floor().max(1.0) as usize
    }
    pub fn breakdown_visible(self) -> usize {
        ((height(self.breakdown) - 45.0) / 36.0).floor().max(1.0) as usize
    }
    pub fn in_sidebar(self, x: f32, y: f32) -> bool {
        contains(self.sidebar, x, y)
    }
    pub fn in_breakdown(self, x: f32, y: f32) -> bool {
        contains(self.breakdown, x, y)
    }
    fn sidebar_row(self, row: usize) -> D2D_RECT_F {
        rect(11.0, 49.0 + row as f32 * 34.0, 133.0, 31.0)
    }
    fn heat_grid(self, heatmap: &Heatmap) -> (f32, f32, f32) {
        let columns = heatmap.column_count.max(1) as f32;
        let available = width(self.heatmap) - 58.0;
        let cell = ((available - 2.0 * (columns - 1.0)) / columns).clamp(3.0, 11.0);
        (self.heatmap.left + 43.0, self.heatmap.top + 55.0, cell)
    }

    pub fn hit(self, data: &DashboardData, x: f32, y: f32) -> Option<Hit> {
        for (index, bounds) in self.periods.into_iter().enumerate() {
            if contains(bounds, x, y) {
                return Some(Hit::Period(Period::ALL[index]));
            }
        }
        if contains(self.previous, x, y) {
            return Some(Hit::Previous);
        }
        if data.can_next() && contains(self.next, x, y) {
            return Some(Hit::Next);
        }
        if contains(self.today, x, y) {
            return Some(Hit::Today);
        }
        for row in 0..self.sidebar_visible() {
            if contains(self.sidebar_row(row), x, y) {
                return data.filter_at(data.sidebar_offset + row).map(Hit::Filter);
            }
        }
        if data.failed && contains(self.retry, x, y) {
            return Some(Hit::Retry);
        }
        let report = data.report.as_ref()?;
        if contains(self.plot, x, y) && !report.buckets.is_empty() && report.total_duration > 0.0 {
            let index =
                ((x - self.plot.left) / width(self.plot) * report.buckets.len() as f32) as usize;
            return (index < report.buckets.len()).then_some(Hit::Bucket(index));
        }
        let (left, top, cell) = self.heat_grid(&report.heatmap);
        let stride = cell + 2.0;
        if x < left || y < top {
            return None;
        }
        let column = ((x - left) / stride) as usize;
        let row = ((y - top) / stride) as usize;
        if column >= report.heatmap.column_count
            || row >= 7
            || (x - left) % stride >= cell
            || (y - top) % stride >= cell
        {
            return None;
        }
        let offset = report.heatmap.days.first().map_or(0, |day| day.row);
        column
            .checked_mul(7)?
            .checked_add(row)?
            .checked_sub(offset)
            .filter(|index| *index < report.heatmap.days.len())
            .map(Hit::Day)
    }
}

fn axis_label(seconds: f64) -> String {
    if seconds >= 3600.0 {
        let hours = seconds / 3600.0;
        if hours.fract() < 0.01 {
            format!("{hours:.0} {}", tr("h"))
        } else {
            format!("{hours:.1} {}", tr("h"))
        }
    } else {
        format!("{:.0} {}", seconds / 60.0, tr("m"))
    }
}

pub struct CrystalRenderer {
    palette: Palette,
    target: ID2D1HwndRenderTarget,
    brush: ID2D1SolidColorBrush,
    heading: IDWriteTextFormat,
    metric: IDWriteTextFormat,
    body: IDWriteTextFormat,
    small: IDWriteTextFormat,
    tiny: IDWriteTextFormat,
}

unsafe fn text_format(
    factory: &IDWriteFactory,
    size: f32,
    weight: DWRITE_FONT_WEIGHT,
) -> Result<IDWriteTextFormat> {
    let format = format(factory, w!("Segoe UI"), size, weight)?;
    let ellipsis = factory.CreateEllipsisTrimmingSign(&format)?;
    format.SetTrimming(
        &DWRITE_TRIMMING {
            granularity: DWRITE_TRIMMING_GRANULARITY_CHARACTER,
            delimiter: 0,
            delimiterCount: 0,
        },
        &ellipsis,
    )?;
    Ok(format)
}

impl CrystalRenderer {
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
        let write: IDWriteFactory = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED)?;
        Ok(Self {
            palette,
            target,
            brush,
            heading: text_format(&write, 24.0, DWRITE_FONT_WEIGHT_SEMI_BOLD)?,
            metric: text_format(&write, 24.0, DWRITE_FONT_WEIGHT_SEMI_BOLD)?,
            body: text_format(&write, 13.0, DWRITE_FONT_WEIGHT_SEMI_BOLD)?,
            small: text_format(&write, 11.0, DWRITE_FONT_WEIGHT_SEMI_BOLD)?,
            tiny: text_format(&write, 9.0, DWRITE_FONT_WEIGHT_NORMAL)?,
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
    unsafe fn outline(&self, bounds: D2D_RECT_F, radius: f32, rgb: u32, opacity: f32) {
        self.brush.SetColor(&color(rgb, opacity));
        self.target
            .DrawRoundedRectangle(&rounded(bounds, radius), &self.brush, 1.0, None);
    }
    unsafe fn surface(&self, bounds: D2D_RECT_F) {
        self.fill(bounds, 12.0, self.palette.surface, 1.0);
        self.outline(bounds, 12.0, self.palette.border, 1.0);
    }
    unsafe fn text(
        &self,
        text: &str,
        format: &IDWriteTextFormat,
        bounds: D2D_RECT_F,
        rgb: u32,
        alignment: DWRITE_TEXT_ALIGNMENT,
    ) {
        let _ = format.SetTextAlignment(alignment);
        self.brush.SetColor(&color(rgb, 1.0));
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
    unsafe fn left(&self, text: &str, format: &IDWriteTextFormat, bounds: D2D_RECT_F, rgb: u32) {
        self.text(text, format, bounds, rgb, DWRITE_TEXT_ALIGNMENT_LEADING);
    }
    unsafe fn centered(
        &self,
        text: &str,
        format: &IDWriteTextFormat,
        bounds: D2D_RECT_F,
        rgb: u32,
    ) {
        self.text(text, format, bounds, rgb, DWRITE_TEXT_ALIGNMENT_CENTER);
    }
    unsafe fn right(&self, text: &str, format: &IDWriteTextFormat, bounds: D2D_RECT_F, rgb: u32) {
        self.text(text, format, bounds, rgb, DWRITE_TEXT_ALIGNMENT_TRAILING);
    }
    unsafe fn dot(&self, x: f32, y: f32, rgb: u32) {
        self.brush.SetColor(&color(rgb, 1.0));
        self.target.FillEllipse(
            &D2D1_ELLIPSE {
                point: point(x, y),
                radiusX: 3.8,
                radiusY: 3.8,
            },
            &self.brush,
        );
    }
    unsafe fn button(&self, bounds: D2D_RECT_F, label: &str, hovered: bool, enabled: bool) {
        self.fill(
            bounds,
            6.0,
            self.palette.ink,
            if hovered && enabled { 0.17 } else { 0.08 },
        );
        self.centered(
            label,
            &self.body,
            bounds,
            if enabled {
                self.palette.ink
            } else {
                self.palette.border
            },
        );
    }

    pub unsafe fn draw(&self, layout: Layout, data: &DashboardData) -> Result<()> {
        self.target.BeginDraw();
        self.target
            .Clear(Some(&color(self.palette.background, 1.0)));
        self.fill(layout.sidebar, 0.0, self.palette.sidebar, 1.0);
        self.left(
            tr("PROJECTS"),
            &self.small,
            rect(20.0, 20.0, 120.0, 24.0),
            self.palette.muted,
        );
        let visible = layout.sidebar_visible();
        for row in 0..visible {
            let index = data.sidebar_offset + row;
            let Some(filter) = data.filter_at(index) else {
                break;
            };
            let bounds = layout.sidebar_row(row);
            if filter == data.filter {
                self.fill(bounds, 7.0, self.palette.focus, 0.17);
            } else if data.hover == Some(Hit::Filter(filter)) {
                self.fill(bounds, 7.0, self.palette.ink, 0.07);
            }
            let project = index
                .checked_sub(2)
                .and_then(|index| data.projects.get(index));
            let name = match filter {
                Filter::All => tr("All projects"),
                Filter::Unassigned => tr("No project"),
                Filter::Project(_) => {
                    project.map_or(tr("Project"), |project| project.name.as_str())
                }
            };
            let rgb = project.map_or(self.palette.muted, |project| project.color.rgb());
            if filter == Filter::All {
                for dx in [0.0, 5.0] {
                    for dy in [0.0, 5.0] {
                        self.outline(
                            rect(bounds.left + 9.0 + dx, bounds.top + 10.0 + dy, 4.0, 4.0),
                            0.7,
                            self.palette.ink,
                            0.9,
                        );
                    }
                }
            } else {
                self.dot(bounds.left + 12.0, bounds.top + 15.5, rgb);
            }
            self.left(
                name,
                &self.body,
                rect(
                    bounds.left + 24.0,
                    bounds.top,
                    width(bounds) - 31.0,
                    height(bounds),
                ),
                if project.is_some_and(Project::archived) {
                    self.palette.muted
                } else {
                    self.palette.ink
                },
            );
        }
        self.scroll_indicator(
            rect(149.0, 49.0, 2.0, layout.height - 56.0),
            data.projects.len() + 2,
            visible,
            data.sidebar_offset,
        );

        self.left(
            data.title(),
            &self.heading,
            rect(
                layout.content.left,
                17.0,
                (layout.period_group.left - layout.content.left - 16.0).max(1.0),
                35.0,
            ),
            self.palette.ink,
        );
        self.fill(layout.period_group, 7.0, self.palette.ink, 0.09);
        for (index, period) in Period::ALL.into_iter().enumerate() {
            let bounds = layout.periods[index];
            if period == data.selection.period || data.hover == Some(Hit::Period(period)) {
                self.fill(bounds, 7.0, self.palette.ink, 0.15);
            }
            self.centered(tr(period.label()), &self.body, bounds, self.palette.ink);
        }
        self.button(
            layout.previous,
            "‹",
            data.hover == Some(Hit::Previous),
            true,
        );
        self.left(
            &ui::range_label(data.selection),
            &self.body,
            layout.date_label,
            self.palette.muted,
        );
        self.button(
            layout.next,
            "›",
            data.hover == Some(Hit::Next),
            data.can_next(),
        );
        self.button(
            layout.today,
            tr("Today"),
            data.hover == Some(Hit::Today),
            true,
        );
        if data.failed {
            self.surface(rect(
                layout.content.left,
                106.0,
                width(layout.content),
                108.0,
            ));
            self.left(
                tr("Could not load analytics."),
                &self.body,
                rect(
                    layout.content.left + 18.0,
                    121.0,
                    width(layout.content) - 36.0,
                    28.0,
                ),
                self.palette.ink,
            );
            self.button(
                layout.retry,
                tr("Retry"),
                data.hover == Some(Hit::Retry),
                true,
            );
        } else if let Some(report) = &data.report {
            self.metrics(layout, report);
            self.chart(layout, report, data.hover);
            self.breakdown(layout, report, data.breakdown_offset);
            self.heatmap(layout, report, data);
        }
        self.target.EndDraw(None, None)
    }

    unsafe fn metrics(&self, layout: Layout, report: &Report) {
        let metrics = [
            (tr("Focus time"), duration_text(report.total_duration)),
            (tr("Sessions"), report.session_count.to_string()),
            (
                if report.period == Period::Day {
                    tr("Average session")
                } else {
                    tr("Daily average")
                },
                duration_text(report.average_duration),
            ),
        ];
        for (bounds, (label, value)) in layout.metrics.into_iter().zip(metrics) {
            self.surface(bounds);
            self.left(
                label,
                &self.small,
                rect(
                    bounds.left + 15.0,
                    bounds.top + 10.0,
                    width(bounds) - 30.0,
                    20.0,
                ),
                self.palette.muted,
            );
            self.left(
                &value,
                &self.metric,
                rect(
                    bounds.left + 15.0,
                    bounds.top + 34.0,
                    width(bounds) - 30.0,
                    36.0,
                ),
                self.palette.ink,
            );
        }
    }

    unsafe fn chart(&self, layout: Layout, report: &Report, hover: Option<Hit>) {
        self.surface(layout.chart);
        self.left(
            tr("Focus over time"),
            &self.body,
            rect(
                layout.chart.left + 15.0,
                layout.chart.top + 10.0,
                width(layout.chart) - 30.0,
                24.0,
            ),
            self.palette.ink,
        );
        if report.total_duration <= 0.0 || report.buckets.is_empty() {
            self.centered(
                tr("No focus time in this period"),
                &self.small,
                rect(
                    layout.chart.left + 15.0,
                    layout.chart.top + 40.0,
                    width(layout.chart) - 30.0,
                    height(layout.chart) - 55.0,
                ),
                self.palette.muted,
            );
            return;
        }
        let plot = layout.plot;
        let max = report
            .buckets
            .iter()
            .map(|bucket| bucket.total())
            .fold(60.0, f64::max);
        let unit = if max <= 3600.0 { 900.0 } else { 3600.0 };
        let maximum = (max / unit).ceil() * unit;
        for tick in 0..=3 {
            let y = plot.bottom - height(plot) * tick as f32 / 3.0;
            self.brush.SetColor(&color(self.palette.ink, 0.16));
            self.target.DrawLine(
                point(plot.left, y),
                point(plot.right, y),
                &self.brush,
                0.8,
                None,
            );
            self.right(
                &axis_label(maximum * tick as f64 / 3.0),
                &self.tiny,
                rect(layout.chart.left + 4.0, y - 9.0, 37.0, 18.0),
                self.palette.muted,
            );
        }
        let step = width(plot) / report.buckets.len() as f32;
        let bar_width = (step * 0.6).clamp(2.0, 13.0);
        let tick_stride = report.buckets.len().div_ceil(7).max(1);
        for (index, bucket) in report.buckets.iter().enumerate() {
            let center = plot.left + step * (index as f32 + 0.5);
            let mut bottom = plot.bottom;
            for project in &report.projects {
                if let Some(duration) = bucket.durations.get(&project.project_id) {
                    if *duration <= 0.0 {
                        continue;
                    }
                    let bar_height =
                        (height(plot) * (*duration / maximum) as f32).min(bottom - plot.top);
                    self.fill(
                        rect(
                            center - bar_width * 0.5,
                            bottom - bar_height,
                            bar_width,
                            bar_height,
                        ),
                        0.7,
                        project
                            .color
                            .map_or(self.palette.muted, |color| color.rgb()),
                        1.0,
                    );
                    bottom -= bar_height;
                }
            }
            if index % tick_stride == 0 {
                self.centered(
                    tr(&bucket.label),
                    &self.tiny,
                    rect(center - 24.0, plot.bottom + 5.0, 48.0, 19.0),
                    self.palette.muted,
                );
            }
        }
        if let Some(Hit::Bucket(index)) = hover {
            if let Some(bucket) = report.buckets.get(index) {
                let center = (plot.left + step * (index as f32 + 0.5))
                    .clamp(plot.left + 53.0, plot.right - 53.0);
                let bounds = rect(center - 53.0, plot.top + 4.0, 106.0, 39.0);
                self.fill(bounds, 7.0, self.palette.background, 0.96);
                self.outline(bounds, 7.0, self.palette.border, 1.0);
                self.centered(
                    tr(&bucket.label),
                    &self.tiny,
                    rect(bounds.left, bounds.top + 1.0, width(bounds), 16.0),
                    self.palette.muted,
                );
                self.centered(
                    &duration_text(bucket.total()),
                    &self.small,
                    rect(bounds.left, bounds.top + 17.0, width(bounds), 20.0),
                    self.palette.ink,
                );
            }
        }
    }

    unsafe fn scroll_indicator(
        &self,
        track: D2D_RECT_F,
        total: usize,
        visible: usize,
        offset: usize,
    ) {
        if total <= visible {
            return;
        }
        self.fill(track, 1.0, self.palette.ink, 0.06);
        let thumb = (height(track) * visible as f32 / total as f32).max(10.0);
        let start = track.top + (height(track) - thumb) * offset as f32 / (total - visible) as f32;
        self.fill(
            rect(track.left, start, width(track), thumb),
            1.0,
            self.palette.muted,
            0.65,
        );
    }

    unsafe fn breakdown(&self, layout: Layout, report: &Report, offset: usize) {
        let bounds = layout.breakdown;
        self.surface(bounds);
        self.left(
            tr("By project"),
            &self.body,
            rect(
                bounds.left + 15.0,
                bounds.top + 10.0,
                width(bounds) - 30.0,
                24.0,
            ),
            self.palette.ink,
        );
        if report.projects.is_empty() {
            self.left(
                tr("No focus time"),
                &self.small,
                rect(
                    bounds.left + 15.0,
                    bounds.top + 40.0,
                    width(bounds) - 30.0,
                    24.0,
                ),
                self.palette.muted,
            );
            return;
        }
        let visible = layout.breakdown_visible();
        for (row, project) in report
            .projects
            .iter()
            .skip(offset)
            .take(visible)
            .enumerate()
        {
            let top = bounds.top + 40.0 + 36.0 * row as f32;
            let rgb = project
                .color
                .map_or(self.palette.muted, |color| color.rgb());
            self.dot(bounds.left + 18.0, top + 9.0, rgb);
            self.left(
                project.name.as_deref().unwrap_or(tr("No project")),
                &self.small,
                rect(bounds.left + 28.0, top, 95.0, 20.0),
                self.palette.ink,
            );
            self.right(
                &duration_text(project.duration),
                &self.small,
                rect(bounds.left + 123.0, top, width(bounds) - 138.0, 20.0),
                self.palette.ink,
            );
            let track = rect(bounds.left + 15.0, top + 23.0, width(bounds) - 30.0, 4.0);
            self.fill(track, 2.0, self.palette.ink, 0.10);
            self.fill(
                rect(
                    track.left,
                    track.top,
                    width(track) * (project.duration / report.total_duration.max(1.0)) as f32,
                    4.0,
                ),
                2.0,
                rgb,
                1.0,
            );
        }
        self.scroll_indicator(
            rect(
                bounds.right - 5.0,
                bounds.top + 39.0,
                2.0,
                height(bounds) - 52.0,
            ),
            report.projects.len(),
            visible,
            offset,
        );
    }

    unsafe fn heat_cell(&self, bounds: D2D_RECT_F, duration: f64) {
        let opacity = if duration <= 0.0 {
            0.13
        } else if duration <= 1800.0 {
            0.25
        } else if duration <= 3600.0 {
            0.48
        } else if duration <= 7200.0 {
            0.72
        } else {
            1.0
        };
        self.fill(
            bounds,
            2.0,
            if duration <= 0.0 {
                self.palette.muted
            } else {
                self.palette.focus
            },
            opacity,
        );
    }

    unsafe fn heatmap(&self, layout: Layout, report: &Report, data: &DashboardData) {
        let bounds = layout.heatmap;
        self.surface(bounds);
        self.left(
            tr("Activity"),
            &self.body,
            rect(bounds.left + 15.0, bounds.top + 10.0, 63.0, 22.0),
            self.palette.ink,
        );
        self.left(
            &report.heatmap.year.to_string(),
            &self.small,
            rect(bounds.left + 80.0, bounds.top + 10.0, 60.0, 22.0),
            self.palette.muted,
        );
        if let Some(Hit::Day(index)) = data.hover {
            if let Some(day) = report.heatmap.days.get(index) {
                self.right(
                    &format!(
                        "{} · {}",
                        ui::short_date(day.date),
                        duration_text(day.duration)
                    ),
                    &self.small,
                    rect(
                        bounds.left + 150.0,
                        bounds.top + 10.0,
                        width(bounds) - 165.0,
                        22.0,
                    ),
                    self.palette.ink,
                );
            }
        }
        let (left, top, cell) = layout.heat_grid(&report.heatmap);
        let stride = cell + 2.0;
        for row in [0, 2, 4] {
            self.left(
                tr(WEEKDAYS[row]),
                &self.tiny,
                rect(bounds.left + 15.0, top + row as f32 * stride, 27.0, cell),
                self.palette.muted,
            );
        }
        let mut last_label = left - 40.0;
        for day in &report.heatmap.days {
            let x = left + day.column as f32 * stride;
            let y = top + day.row as f32 * stride;
            if day.date.day() == 1 && x - last_label >= 27.0 {
                self.left(
                    tr(MONTHS[day.date.month0() as usize]),
                    &self.tiny,
                    rect(x, top - 17.0, 29.0, 15.0),
                    self.palette.muted,
                );
                last_label = x;
            }
            let cell_bounds = rect(x, y, cell, cell);
            self.heat_cell(cell_bounds, day.duration);
            if data.selection.period == Period::Day && data.selection.anchor == day.date {
                self.outline(cell_bounds, 2.0, self.palette.ink, 0.9);
            }
        }
        let legend_x = bounds.right - 153.0;
        let legend_y = bounds.bottom - 24.0;
        self.left(
            tr("Less"),
            &self.tiny,
            rect(legend_x, legend_y - 2.0, 29.0, 16.0),
            self.palette.muted,
        );
        for (index, duration) in [0.0, 900.0, 2700.0, 5400.0, 9000.0].into_iter().enumerate() {
            self.heat_cell(
                rect(legend_x + 30.0 + index as f32 * 14.0, legend_y, 11.0, 11.0),
                duration,
            );
        }
        self.left(
            tr("More"),
            &self.tiny,
            rect(legend_x + 101.0, legend_y - 2.0, 43.0, 16.0),
            self.palette.muted,
        );
    }
}

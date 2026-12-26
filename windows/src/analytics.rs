use crate::sessions::ProjectColor;
use chrono::{Datelike, Days, Months, NaiveDate, TimeDelta, TimeZone, Timelike};
use std::collections::{HashMap, HashSet};
use uuid::Uuid;

pub const MONTHS: [&str; 12] = [
    "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
];
pub const WEEKDAYS: [&str; 7] = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"];

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Period {
    Day,
    #[default]
    Week,
    Month,
    Year,
}

impl Period {
    pub const ALL: [Self; 4] = [Self::Day, Self::Week, Self::Month, Self::Year];

    pub fn label(self) -> &'static str {
        match self {
            Self::Day => "Day",
            Self::Week => "Week",
            Self::Month => "Month",
            Self::Year => "Year",
        }
    }

    pub fn dates(self, anchor: NaiveDate) -> Option<DateSpan> {
        let start = match self {
            Self::Day => anchor,
            Self::Week => anchor
                .checked_sub_days(Days::new(anchor.weekday().num_days_from_monday() as u64))?,
            Self::Month => anchor.with_day(1)?,
            Self::Year => NaiveDate::from_ymd_opt(anchor.year(), 1, 1)?,
        };
        let end = match self {
            Self::Day => start.checked_add_days(Days::new(1)),
            Self::Week => start.checked_add_days(Days::new(7)),
            Self::Month => start.checked_add_months(Months::new(1)),
            Self::Year => start.checked_add_months(Months::new(12)),
        }?;
        Some(DateSpan { start, end })
    }

    pub fn range_label(self, anchor: NaiveDate) -> String {
        let Some(span) = self.dates(anchor) else {
            return "—".to_owned();
        };
        match self {
            Self::Day => span.start.format("%B %-d, %Y").to_string(),
            Self::Month => span.start.format("%B %Y").to_string(),
            Self::Year => span.start.year().to_string(),
            Self::Week => {
                let last = span.end.pred_opt().unwrap_or(span.start);
                if last.year() != span.start.year() {
                    format!(
                        "{} · {}",
                        span.start.format("%b %-d, %Y"),
                        last.format("%b %-d, %Y")
                    )
                } else if last.month() != span.start.month() {
                    format!(
                        "{} – {}",
                        span.start.format("%b %-d"),
                        last.format("%b %-d, %Y")
                    )
                } else {
                    format!(
                        "{} {}–{}, {}",
                        MONTHS[span.start.month0() as usize],
                        span.start.day(),
                        last.day(),
                        last.year()
                    )
                }
            }
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DateSpan {
    pub start: NaiveDate,
    pub end: NaiveDate,
}

impl DateSpan {
    pub fn contains(self, date: NaiveDate) -> bool {
        self.start <= date && date < self.end
    }
    fn interval<T: TimeZone>(self, zone: &T) -> Option<Range> {
        Some(Range {
            start: midnight(self.start, zone)?,
            end: midnight(self.end, zone)?,
        })
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Selection {
    pub period: Period,
    pub anchor: NaiveDate,
}

impl Selection {
    pub fn new(today: NaiveDate) -> Self {
        Self {
            period: Period::Week,
            anchor: today,
        }
    }

    pub fn select_period(&mut self, period: Period, today: NaiveDate) {
        if self.period == period {
            return;
        }
        if self
            .period
            .dates(self.anchor)
            .is_some_and(|span| span.contains(today))
        {
            self.anchor = today;
        }
        self.period = period;
    }

    pub fn navigate(&mut self, direction: i32, today: NaiveDate) {
        let Some(span) = self.period.dates(self.anchor) else {
            return;
        };
        let destination = if direction < 0 {
            span.start.pred_opt()
        } else {
            if span.end > today {
                return;
            }
            Some(span.end)
        };
        let Some(destination) = destination else {
            return;
        };
        let Some(span) = self.period.dates(destination) else {
            return;
        };
        if !(1..=9998).contains(&span.start.year()) {
            return;
        }
        self.anchor = if span.contains(today) {
            today
        } else {
            span.start
        };
    }

    pub fn select_day(&mut self, date: NaiveDate) {
        self.period = Period::Day;
        self.anchor = date;
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum Filter {
    #[default]
    All,
    Unassigned,
    Project(Uuid),
}

impl Filter {
    pub fn includes(self, project_id: Option<Uuid>) -> bool {
        match self {
            Self::All => true,
            Self::Unassigned => project_id.is_none(),
            Self::Project(id) => project_id == Some(id),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Range {
    pub start: f64,
    pub end: f64,
}

impl Range {
    pub fn covers(self, other: Self) -> bool {
        self.start <= other.start && self.end >= other.end
    }
}

#[derive(Clone, Debug)]
pub struct AnalyticsSegment {
    pub session_id: Uuid,
    pub project_id: Option<Uuid>,
    pub project_name: Option<String>,
    pub project_color: Option<ProjectColor>,
    pub started_at: f64,
    pub ended_at: f64,
    pub actual_duration: f64,
}

#[derive(Clone, Debug)]
pub struct ProjectTotal {
    pub project_id: Option<Uuid>,
    pub name: Option<String>,
    pub color: Option<ProjectColor>,
    pub duration: f64,
}

#[derive(Clone, Debug)]
pub struct Bucket {
    pub range: Range,
    pub label: String,
    pub durations: HashMap<Option<Uuid>, f64>,
}

impl Bucket {
    pub fn total(&self) -> f64 {
        self.durations.values().sum()
    }
}

#[derive(Clone, Debug)]
pub struct ActivityDay {
    pub date: NaiveDate,
    pub column: usize,
    pub row: usize,
    pub duration: f64,
}

#[derive(Clone, Debug)]
pub struct Heatmap {
    pub year: i32,
    pub column_count: usize,
    pub days: Vec<ActivityDay>,
}

#[derive(Clone, Debug)]
pub struct Report {
    pub period: Period,
    pub range: Range,
    pub total_duration: f64,
    pub session_count: usize,
    pub average_duration: f64,
    pub buckets: Vec<Bucket>,
    pub projects: Vec<ProjectTotal>,
    pub heatmap: Heatmap,
}

// Calendar boundaries use the system time zone. If a midnight is skipped
// (e.g. a clock change), use the first valid instant on or after that date.
fn midnight<T: TimeZone>(date: NaiveDate, zone: &T) -> Option<f64> {
    let start = date.and_hms_opt(0, 0, 0)?;
    for minutes in 0..=1440 {
        let local = start.checked_add_signed(TimeDelta::minutes(minutes))?;
        if let Some(instant) = zone.from_local_datetime(&local).earliest() {
            return Some(instant.timestamp() as f64);
        }
    }
    None
}

pub fn source_interval<T: TimeZone>(selection: Selection, zone: &T) -> Option<Range> {
    let period = selection.period.dates(selection.anchor)?.interval(zone)?;
    let year = Period::Year.dates(selection.anchor)?.interval(zone)?;
    Some(Range {
        start: period.start.min(year.start),
        end: period.end.max(year.end),
    })
}

fn calendar_intervals<T: TimeZone>(
    span: DateSpan,
    months: bool,
    zone: &T,
) -> Option<Vec<(NaiveDate, Range)>> {
    let mut result = Vec::new();
    let mut day = span.start;
    let mut start = midnight(day, zone)?;
    while day < span.end {
        let next = if months {
            day.checked_add_months(Months::new(1))
        } else {
            day.succ_opt()
        }?
        .min(span.end);
        let end = midnight(next, zone)?;
        result.push((day, Range { start, end }));
        day = next;
        start = end;
    }
    Some(result)
}

fn make_buckets<T: TimeZone>(period: Period, span: DateSpan, zone: &T) -> Option<Vec<Bucket>> {
    if period == Period::Day {
        let range = span.interval(zone)?;
        let mut start = range.start;
        let mut buckets = Vec::new();
        while start < range.end {
            let end = (start + 3600.0).min(range.end);
            let local = zone.timestamp_opt(start as i64, 0).single()?;
            let label = format!("{:02}:{:02}", local.hour(), local.minute());
            buckets.push(Bucket {
                range: Range { start, end },
                label,
                durations: HashMap::new(),
            });
            start = end;
        }
        return Some(buckets);
    }
    Some(
        calendar_intervals(span, period == Period::Year, zone)?
            .into_iter()
            .map(|(date, range)| {
                let label = match period {
                    Period::Week => {
                        WEEKDAYS[date.weekday().num_days_from_monday() as usize].to_owned()
                    }
                    Period::Month => date.day().to_string(),
                    Period::Year => MONTHS[date.month0() as usize].to_owned(),
                    Period::Day => unreachable!(),
                };
                Bucket {
                    range,
                    label,
                    durations: HashMap::new(),
                }
            })
            .collect(),
    )
}

fn contribution(segment: &AnalyticsSegment, range: Range) -> f64 {
    let overlap = segment.ended_at.min(range.end) - segment.started_at.max(range.start);
    if overlap <= 0.0 {
        return 0.0;
    }
    segment.actual_duration * (overlap / (segment.ended_at - segment.started_at)).min(1.0)
}

fn distribute(segment: &AnalyticsSegment, ranges: &[Range], mut add: impl FnMut(usize, f64)) {
    let first = ranges.partition_point(|range| range.end <= segment.started_at);
    for (index, range) in ranges.iter().copied().enumerate().skip(first) {
        if range.start >= segment.ended_at {
            break;
        }
        let duration = contribution(segment, range);
        if duration > 0.0 {
            add(index, duration);
        }
    }
}

pub fn report<T: TimeZone>(
    segments: &[AnalyticsSegment],
    selection: Selection,
    filter: Filter,
    zone: &T,
    today: NaiveDate,
) -> Option<Report> {
    let period = selection.period;
    let span = period.dates(selection.anchor)?;
    let range = span.interval(zone)?;
    let year = Period::Year.dates(selection.anchor)?;
    let mut buckets = make_buckets(period, span, zone)?;
    let year_intervals = calendar_intervals(year, false, zone)?;
    let offset = year.start.weekday().num_days_from_monday() as usize;
    let mut days: Vec<_> = year_intervals
        .iter()
        .enumerate()
        .map(|(index, (date, _))| {
            let position = offset + index;
            ActivityDay {
                date: *date,
                column: position / 7,
                row: position % 7,
                duration: 0.0,
            }
        })
        .collect();
    let bucket_ranges: Vec<_> = buckets.iter().map(|bucket| bucket.range).collect();
    let day_ranges: Vec<_> = year_intervals
        .iter()
        .map(|(_, interval)| *interval)
        .collect();
    let mut projects: HashMap<Option<Uuid>, ProjectTotal> = HashMap::new();
    let mut sessions = HashSet::new();
    let mut total_duration = 0.0;
    for segment in segments
        .iter()
        .filter(|segment| filter.includes(segment.project_id))
    {
        if !segment.actual_duration.is_finite()
            || segment.actual_duration <= 0.0
            || !segment.started_at.is_finite()
            || !segment.ended_at.is_finite()
            || segment.ended_at <= segment.started_at
        {
            continue;
        }
        let duration = contribution(segment, range);
        if duration > 0.0 {
            total_duration += duration;
            sessions.insert(segment.session_id);
            projects
                .entry(segment.project_id)
                .or_insert_with(|| ProjectTotal {
                    project_id: segment.project_id,
                    name: segment.project_name.clone(),
                    color: segment.project_color,
                    duration: 0.0,
                })
                .duration += duration;
            distribute(segment, &bucket_ranges, |index, duration| {
                *buckets[index]
                    .durations
                    .entry(segment.project_id)
                    .or_default() += duration;
            });
        }
        distribute(segment, &day_ranges, |index, duration| {
            days[index].duration += duration
        });
    }
    let mut projects: Vec<_> = projects.into_values().collect();
    projects.sort_by(|left, right| {
        right
            .duration
            .total_cmp(&left.duration)
            .then_with(|| left.project_id.cmp(&right.project_id))
    });
    let elapsed_days = today
        .succ_opt()
        .unwrap_or(today)
        .min(span.end)
        .signed_duration_since(span.start)
        .num_days()
        .max(1);
    let divisor = if period == Period::Day {
        sessions.len().max(1) as f64
    } else {
        elapsed_days as f64
    };
    Some(Report {
        period,
        range,
        total_duration,
        session_count: sessions.len(),
        average_duration: total_duration / divisor,
        buckets,
        projects,
        heatmap: Heatmap {
            year: year.start.year(),
            column_count: days.last().map_or(53, |day| day.column + 1),
            days,
        },
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::Utc;
    use chrono_tz::America::New_York;

    fn date(year: i32, month: u32, day: u32) -> NaiveDate {
        NaiveDate::from_ymd_opt(year, month, day).unwrap()
    }

    fn instant(day: NaiveDate, hour: u32, minute: u32) -> f64 {
        Utc.from_utc_datetime(&day.and_hms_opt(hour, minute, 0).unwrap())
            .timestamp() as f64
    }

    fn entry(session: Uuid, project: Option<Uuid>, start: f64, duration: f64) -> AnalyticsSegment {
        AnalyticsSegment {
            session_id: session,
            project_id: project,
            project_name: project.map(|_| "Project".to_owned()),
            project_color: project.map(|_| ProjectColor::Purple),
            started_at: start,
            ended_at: start + duration,
            actual_duration: duration,
        }
    }

    fn selection(period: Period, anchor: NaiveDate) -> Selection {
        Selection { period, anchor }
    }

    #[test]
    fn zoom_and_navigation_preserve_historical_day_and_return_to_today() {
        let today = date(2026, 12, 26);
        let mut selected = Selection::new(date(2026, 12, 21));
        selected.select_period(Period::Day, today);
        assert_eq!(selected.anchor, today);
        selected.select_period(Period::Week, today);
        selected.navigate(-1, today);
        assert_eq!(selected.anchor, date(2026, 12, 14));
        selected.navigate(1, today);
        assert_eq!(selected.anchor, today);
        selected.navigate(1, today);
        assert_eq!(selected.anchor, today);
        let historical = date(2026, 12, 9);
        selected.select_day(historical);
        selected.select_period(Period::Week, today);
        selected.select_period(Period::Day, today);
        assert_eq!(selected.anchor, historical);
    }

    #[test]
    fn split_at_midnight_and_year_boundary_including_week_source_union() {
        let dec = date(2026, 12, 31);
        let jan = date(2027, 1, 1);
        let today = date(2027, 1, 2);
        let session = entry(Uuid::new_v4(), None, instant(dec, 23, 50), 1200.0);
        let first = report(
            std::slice::from_ref(&session),
            selection(Period::Day, dec),
            Filter::All,
            &Utc,
            today,
        )
        .unwrap();
        let next = report(
            std::slice::from_ref(&session),
            selection(Period::Day, jan),
            Filter::All,
            &Utc,
            today,
        )
        .unwrap();
        assert_eq!(first.total_duration, 600.0);
        assert_eq!(next.total_duration, 600.0);
        assert_eq!(first.buckets.last().unwrap().total(), 600.0);
        assert_eq!(next.buckets.first().unwrap().total(), 600.0);
        assert_eq!(first.heatmap.days.last().unwrap().duration, 600.0);
        assert_eq!(next.heatmap.days.first().unwrap().duration, 600.0);
        let week = report(
            std::slice::from_ref(&session),
            selection(Period::Week, jan),
            Filter::All,
            &Utc,
            today,
        )
        .unwrap();
        assert_eq!(week.total_duration, 1200.0);
        assert_eq!(week.session_count, 1);
        let source = source_interval(selection(Period::Week, jan), &Utc).unwrap();
        assert_eq!(source.start, instant(date(2026, 12, 28), 0, 0));
        assert_eq!(source.end, instant(date(2028, 1, 1), 0, 0));
        assert!(source.covers(source_interval(selection(Period::Month, jan), &Utc).unwrap()));
    }

    #[test]
    fn project_breakdown_filter_and_distinct_sessions() {
        let project = Uuid::new_v4();
        let other = Uuid::new_v4();
        let session = Uuid::new_v4();
        let today = date(2026, 5, 20);
        let entries = [
            entry(
                session,
                Some(project),
                instant(date(2026, 5, 18), 9, 0),
                600.0,
            ),
            entry(
                session,
                Some(project),
                instant(date(2026, 5, 18), 11, 0),
                900.0,
            ),
            entry(
                Uuid::new_v4(),
                Some(other),
                instant(date(2026, 5, 19), 10, 0),
                1200.0,
            ),
            entry(Uuid::new_v4(), None, instant(today, 10, 0), 300.0),
        ];
        let weekly = report(
            &entries,
            selection(Period::Week, today),
            Filter::All,
            &Utc,
            today,
        )
        .unwrap();
        assert_eq!(weekly.total_duration, 3000.0);
        assert_eq!(weekly.session_count, 3);
        assert_eq!(weekly.average_duration, 1000.0);
        assert_eq!(
            weekly
                .projects
                .iter()
                .map(|project| project.duration)
                .collect::<Vec<_>>(),
            vec![1500.0, 1200.0, 300.0]
        );
        assert_eq!(
            weekly.buckets.iter().map(Bucket::total).sum::<f64>(),
            3000.0
        );
        let month = report(
            &entries,
            selection(Period::Month, today),
            Filter::Project(project),
            &Utc,
            today,
        )
        .unwrap();
        assert_eq!(month.total_duration, 1500.0);
        assert_eq!(month.session_count, 1);
        assert_eq!(
            month
                .heatmap
                .days
                .iter()
                .map(|day| day.duration)
                .sum::<f64>(),
            1500.0
        );
        let year = report(
            &entries,
            selection(Period::Year, today),
            Filter::Unassigned,
            &Utc,
            today,
        )
        .unwrap();
        assert_eq!(year.total_duration, 300.0);
        assert_eq!(year.projects[0].project_id, None);
        assert_eq!(year.buckets.len(), 12);
        let daily = report(
            &entries,
            selection(Period::Day, date(2026, 5, 18)),
            Filter::All,
            &Utc,
            today,
        )
        .unwrap();
        assert_eq!(daily.average_duration, 1500.0);
        assert_eq!(daily.session_count, 1);
    }

    #[test]
    fn empty_leap_year_has_all_days_and_correct_columns() {
        let today = date(2024, 2, 29);
        let report = report(&[], selection(Period::Day, today), Filter::All, &Utc, today).unwrap();
        assert_eq!(report.total_duration, 0.0);
        assert_eq!(report.average_duration, 0.0);
        assert_eq!(report.buckets.len(), 24);
        assert_eq!(report.heatmap.days.len(), 366);
        assert!((53..=54).contains(&report.heatmap.column_count));
        assert!(report.heatmap.days.iter().all(|day| day.row < 7));
    }

    #[test]
    fn daylight_saving_days_have_twenty_three_and_twenty_five_hour_buckets() {
        for (day, hours) in [(date(2026, 3, 8), 23), (date(2026, 11, 1), 25)] {
            let start = midnight(day, &New_York).unwrap();
            let segment = entry(Uuid::new_v4(), None, start, hours as f64 * 3600.0);
            let report = report(
                &[segment],
                selection(Period::Day, day),
                Filter::All,
                &New_York,
                day,
            )
            .unwrap();
            assert_eq!(report.buckets.len(), hours);
            assert_eq!(report.total_duration, hours as f64 * 3600.0);
            assert_eq!(
                report.buckets.iter().map(Bucket::total).sum::<f64>(),
                report.total_duration
            );
        }
    }

    #[test]
    fn proportionally_splits_actual_duration_when_wall_span_differs() {
        let day = date(2026, 5, 18);
        let next = day.succ_opt().unwrap();
        let mut segment = entry(Uuid::new_v4(), None, instant(day, 23, 50), 1200.0);
        segment.actual_duration = 600.0;
        let first = report(
            std::slice::from_ref(&segment),
            selection(Period::Day, day),
            Filter::All,
            &Utc,
            next,
        )
        .unwrap();
        let second = report(
            &[segment],
            selection(Period::Day, next),
            Filter::All,
            &Utc,
            next,
        )
        .unwrap();
        assert_eq!(first.total_duration, 300.0);
        assert_eq!(second.total_duration, 300.0);
    }
}

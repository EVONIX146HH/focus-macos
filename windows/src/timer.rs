use serde::{Deserialize, Serialize};
use std::time::Duration;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Phase {
    Focus,
    ShortBreak,
    LongBreak,
}

impl Phase {
    pub fn label(self) -> &'static str {
        match self {
            Self::Focus => "Focus",
            Self::ShortBreak => "Short break",
            Self::LongBreak => "Long break",
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum RunState {
    Ready,
    Running,
    Paused,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Configuration {
    #[serde(rename = "focusDuration", with = "duration_seconds")]
    pub focus: Duration,
    #[serde(rename = "shortBreakDuration", with = "duration_seconds")]
    pub short_break: Duration,
    #[serde(rename = "longBreakDuration", with = "duration_seconds")]
    pub long_break: Duration,
    #[serde(rename = "focusSessionsPerCycle")]
    pub sessions_per_cycle: u32,
}

mod duration_seconds {
    use serde::{Deserialize, Deserializer, Serializer};
    use std::time::Duration;

    pub fn serialize<S: Serializer>(value: &Duration, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_f64(value.as_secs_f64())
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(deserializer: D) -> Result<Duration, D::Error> {
        let seconds = f64::deserialize(deserializer)?;
        Duration::try_from_secs_f64(seconds).map_err(serde::de::Error::custom)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Checkpoint {
    pub phase: Phase,
    pub state: RunState,
    #[serde(rename = "remainingDuration", with = "duration_seconds")]
    pub remaining: Duration,
    pub completed_focus_sessions: u32,
    #[serde(default)]
    pub configuration: Option<Configuration>,
}

impl Default for Configuration {
    fn default() -> Self {
        Self {
            focus: Duration::from_secs(25 * 60),
            short_break: Duration::from_secs(5 * 60),
            long_break: Duration::from_secs(15 * 60),
            sessions_per_cycle: 4,
        }
    }
}

impl Configuration {
    fn duration(self, phase: Phase) -> Duration {
        match phase {
            Phase::Focus => self.focus,
            Phase::ShortBreak => self.short_break,
            Phase::LongBreak => self.long_break,
        }
    }

    fn valid(self) -> bool {
        let maximum = Duration::from_secs(24 * 60 * 60);
        [self.focus, self.short_break, self.long_break]
            .into_iter()
            .all(|duration| !duration.is_zero() && duration <= maximum)
            && (1..=100).contains(&self.sessions_per_cycle)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Snapshot {
    pub phase: Phase,
    pub state: RunState,
    pub remaining: Duration,
    pub duration: Duration,
    pub completed_focus_sessions: u32,
    pub sessions_per_cycle: u32,
}

impl Snapshot {
    pub fn time_text(self) -> String {
        let seconds = self.remaining.as_secs() + u64::from(self.remaining.subsec_nanos() != 0);
        format!("{:02}:{:02}", seconds / 60, seconds % 60)
    }
}

/// All supplied times are elapsed durations from the same monotonic clock.
#[derive(Clone, Debug)]
pub struct Timer {
    configuration: Configuration,
    phase: Phase,
    state: RunState,
    completed: u32,
    remaining_at_anchor: Duration,
    started_at: Option<Duration>,
}

impl Default for Timer {
    fn default() -> Self {
        Self::new(Configuration::default())
    }
}

impl Timer {
    pub fn new(configuration: Configuration) -> Self {
        assert!(configuration.valid(), "Invalid timer configuration");
        Self {
            configuration,
            phase: Phase::Focus,
            state: RunState::Ready,
            completed: 0,
            remaining_at_anchor: configuration.focus,
            started_at: None,
        }
    }

    pub fn snapshot(&self, now: Duration) -> Snapshot {
        Snapshot {
            phase: self.phase,
            state: self.state,
            remaining: self.remaining(now),
            duration: self.configuration.duration(self.phase),
            completed_focus_sessions: self.completed,
            sessions_per_cycle: self.configuration.sessions_per_cycle,
        }
    }

    pub fn checkpoint(&self, now: Duration) -> Checkpoint {
        Checkpoint {
            phase: self.phase,
            state: self.state,
            remaining: self.remaining(now),
            completed_focus_sessions: self.completed,
            configuration: Some(self.configuration),
        }
    }

    /// Interrupted running intervals resume as paused at the last confirmed state.
    pub fn restore(checkpoint: Checkpoint) -> Option<Self> {
        let configuration = checkpoint.configuration.unwrap_or_default();
        if !configuration.valid()
            || checkpoint.remaining.is_zero()
            || checkpoint.remaining > configuration.duration(checkpoint.phase)
            || checkpoint.completed_focus_sessions > configuration.sessions_per_cycle
        {
            return None;
        }
        Some(Self {
            configuration,
            phase: checkpoint.phase,
            state: if checkpoint.state == RunState::Running {
                RunState::Paused
            } else {
                checkpoint.state
            },
            completed: checkpoint.completed_focus_sessions,
            remaining_at_anchor: checkpoint.remaining,
            started_at: None,
        })
    }

    pub fn remaining(&self, now: Duration) -> Duration {
        match self.started_at {
            Some(start) => self
                .remaining_at_anchor
                .saturating_sub(now.saturating_sub(start)),
            None => self.remaining_at_anchor,
        }
    }

    pub fn apply_configuration(&mut self, next: Configuration, recalculate_break: bool) -> bool {
        if self.state != RunState::Ready || !next.valid() || self.configuration == next {
            return false;
        }
        self.configuration = next;
        self.completed = self.completed.min(next.sessions_per_cycle);
        if recalculate_break {
            self.phase = if self.completed >= next.sessions_per_cycle {
                Phase::LongBreak
            } else {
                Phase::ShortBreak
            };
        } else if self.phase != Phase::LongBreak && self.completed >= next.sessions_per_cycle {
            self.phase = Phase::LongBreak;
        }
        self.reset();
        true
    }

    pub fn start(&mut self, now: Duration) {
        if self.state != RunState::Running {
            self.started_at = Some(now);
            self.state = RunState::Running;
        }
    }

    pub fn pause(&mut self, now: Duration) {
        if self.state == RunState::Running && !self.advance_if_finished(now) {
            self.remaining_at_anchor = self.remaining(now);
            self.started_at = None;
            self.state = RunState::Paused;
        }
    }

    pub fn reset(&mut self) {
        self.started_at = None;
        self.state = RunState::Ready;
        self.remaining_at_anchor = self.configuration.duration(self.phase);
    }

    pub fn select_phase(&mut self, phase: Phase) -> bool {
        if self.state != RunState::Ready || phase == self.phase {
            return false;
        }
        if phase == Phase::Focus && self.completed >= self.configuration.sessions_per_cycle {
            self.completed = 0;
        }
        self.phase = phase;
        self.reset();
        true
    }

    pub fn skip(&mut self) {
        self.advance(false);
    }

    pub fn advance_if_finished(&mut self, now: Duration) -> bool {
        if self.state != RunState::Running || !self.remaining(now).is_zero() {
            return false;
        }
        self.advance(true);
        true
    }

    fn advance(&mut self, completed: bool) {
        self.phase = match self.phase {
            Phase::Focus => {
                if completed {
                    self.completed += 1;
                }
                if self.completed >= self.configuration.sessions_per_cycle {
                    Phase::LongBreak
                } else {
                    Phase::ShortBreak
                }
            }
            Phase::ShortBreak => {
                if self.completed >= self.configuration.sessions_per_cycle {
                    self.completed = 0;
                }
                Phase::Focus
            }
            Phase::LongBreak => {
                self.completed = 0;
                Phase::Focus
            }
        };
        self.reset();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn seconds(value: u64) -> Duration {
        Duration::from_secs(value)
    }

    #[test]
    fn default_and_monotonic_countdown() {
        let mut timer = Timer::default();
        assert_eq!(timer.snapshot(seconds(0)).time_text(), "25:00");
        timer.start(seconds(100));
        assert_eq!(timer.snapshot(seconds(160)).time_text(), "24:00");
        assert!(timer.advance_if_finished(seconds(1600)));
        assert_eq!(timer.snapshot(seconds(1600)).time_text(), "05:00");
        assert!(!timer.advance_if_finished(seconds(2000)));
    }

    #[test]
    fn pause_and_resume_preserve_fractional_time() {
        let mut timer = Timer::default();
        timer.start(seconds(10));
        timer.pause(Duration::from_millis(110_250));
        assert_eq!(
            timer.remaining(seconds(1000)),
            Duration::from_millis(1_399_750)
        );
        timer.start(seconds(1000));
        assert_eq!(
            timer.remaining(seconds(1050)),
            Duration::from_millis(1_349_750)
        );
    }

    #[test]
    fn four_completed_focus_intervals_trigger_long_break() {
        let configuration = Configuration {
            focus: seconds(10),
            short_break: seconds(5),
            long_break: seconds(15),
            ..Configuration::default()
        };
        let mut timer = Timer::new(configuration);
        let mut now = Duration::ZERO;
        for session in 1..=4 {
            timer.start(now);
            now += seconds(10);
            assert!(timer.advance_if_finished(now));
            assert_eq!(timer.snapshot(now).completed_focus_sessions, session);
            if session < 4 {
                assert_eq!(timer.snapshot(now).phase, Phase::ShortBreak);
                timer.start(now);
                now += seconds(5);
                assert!(timer.advance_if_finished(now));
            }
        }
        assert_eq!(timer.snapshot(now).phase, Phase::LongBreak);
        timer.start(now);
        assert!(timer.advance_if_finished(now + seconds(15)));
        assert_eq!(
            timer.snapshot(now + seconds(15)).completed_focus_sessions,
            0
        );
    }

    #[test]
    fn skips_and_resets_do_not_count_as_completed() {
        let mut timer = Timer::default();
        timer.start(seconds(0));
        timer.skip();
        assert_eq!(timer.snapshot(seconds(0)).phase, Phase::ShortBreak);
        assert_eq!(timer.snapshot(seconds(0)).completed_focus_sessions, 0);
        timer.start(seconds(1));
        timer.reset();
        assert_eq!(timer.snapshot(seconds(10)).time_text(), "05:00");
        assert_eq!(timer.snapshot(seconds(10)).state, RunState::Ready);
    }

    #[test]
    fn manual_phase_switch_only_when_ready() {
        let mut timer = Timer::default();
        assert!(timer.select_phase(Phase::LongBreak));
        timer.start(seconds(0));
        assert!(!timer.select_phase(Phase::Focus));
        timer.pause(seconds(10));
        assert!(!timer.select_phase(Phase::Focus));
        timer.reset();
        assert!(timer.select_phase(Phase::Focus));
    }
}

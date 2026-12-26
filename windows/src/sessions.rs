use serde::{Deserialize, Serialize};
use std::time::Duration;
use uuid::Uuid;

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub enum ProjectColor {
    #[default]
    Purple,
    Teal,
    Blue,
    Orange,
    Pink,
    Slate,
}

impl ProjectColor {
    pub const ALL: [Self; 6] = [
        Self::Purple,
        Self::Teal,
        Self::Blue,
        Self::Orange,
        Self::Pink,
        Self::Slate,
    ];

    pub fn key(self) -> &'static str {
        match self {
            Self::Purple => "purple",
            Self::Teal => "teal",
            Self::Blue => "blue",
            Self::Orange => "orange",
            Self::Pink => "pink",
            Self::Slate => "slate",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Purple => "Purple",
            Self::Teal => "Teal",
            Self::Blue => "Blue",
            Self::Orange => "Orange",
            Self::Pink => "Pink",
            Self::Slate => "Slate",
        }
    }

    pub fn from_key(key: &str) -> Self {
        Self::ALL
            .into_iter()
            .find(|color| color.key() == key)
            .unwrap_or_default()
    }

    pub fn rgb(self) -> u32 {
        match self {
            Self::Purple => 0x9180e8,
            Self::Teal => 0x4fbaa6,
            Self::Blue => 0x59a3f0,
            Self::Orange => 0xf59e45,
            Self::Pink => 0xde70a8,
            Self::Slate => 0x99abbf,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Project {
    pub id: Uuid,
    pub name: String,
    pub color: ProjectColor,
    pub created_at: f64,
    pub archived_at: Option<f64>,
}

impl Project {
    pub fn archived(&self) -> bool {
        self.archived_at.is_some()
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum SessionStatus {
    Active,
    Completed,
    EndedEarly,
}

impl SessionStatus {
    pub fn key(self) -> &'static str {
        match self {
            Self::Active => "active",
            Self::Completed => "completed",
            Self::EndedEarly => "endedEarly",
        }
    }
    pub fn from_key(key: &str) -> Option<Self> {
        match key {
            "active" => Some(Self::Active),
            "completed" => Some(Self::Completed),
            "endedEarly" => Some(Self::EndedEarly),
            _ => None,
        }
    }
}

// Swift Foundation encodes Date in JSON as seconds since 2001-01-01. The
// relational columns use Unix seconds on both platforms.
mod swift_date {
    use serde::{Deserialize, Deserializer, Serializer};
    const OFFSET: f64 = 978_307_200.0;
    pub fn serialize<S: Serializer>(value: &f64, serializer: S) -> Result<S::Ok, S::Error> {
        serializer.serialize_f64(*value - OFFSET)
    }
    pub fn deserialize<'de, D: Deserializer<'de>>(deserializer: D) -> Result<f64, D::Error> {
        Ok(f64::deserialize(deserializer)? + OFFSET)
    }
    pub mod optional {
        use super::*;
        use serde::Serialize;
        pub fn serialize<S: Serializer>(
            value: &Option<f64>,
            serializer: S,
        ) -> Result<S::Ok, S::Error> {
            value.map(|time| time - OFFSET).serialize(serializer)
        }
        pub fn deserialize<'de, D: Deserializer<'de>>(
            deserializer: D,
        ) -> Result<Option<f64>, D::Error> {
            Ok(Option::<f64>::deserialize(deserializer)?.map(|time| time + OFFSET))
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Session {
    pub id: Uuid,
    #[serde(rename = "projectID", default)]
    pub project_id: Option<Uuid>,
    #[serde(with = "swift_date")]
    pub started_at: f64,
    pub planned_duration: f64,
    pub actual_duration: f64,
    #[serde(default, with = "swift_date::optional")]
    pub ended_at: Option<f64>,
    pub status: SessionStatus,
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ActiveSegment {
    pub id: Uuid,
    #[serde(with = "swift_date")]
    pub started_at: f64,
    pub remaining_at_start: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Segment {
    pub id: Uuid,
    pub session_id: Uuid,
    pub started_at: f64,
    pub ended_at: f64,
    pub actual_duration: f64,
}

#[derive(Clone, Debug, PartialEq)]
pub struct HistoryEntry {
    pub session: Session,
    pub project_name: Option<String>,
    pub project_color: Option<ProjectColor>,
}

#[derive(Clone, Debug, Default)]
pub(crate) struct SessionTracker {
    pub session: Option<Session>,
    pub active_segment: Option<ActiveSegment>,
}

impl SessionTracker {
    pub fn begin(&mut self, project_id: Option<Uuid>, remaining: Duration, wall: f64) {
        let remaining = remaining.as_secs_f64();
        if self.session.is_none() {
            self.session = Some(Session {
                id: Uuid::new_v4(),
                project_id,
                started_at: wall,
                planned_duration: remaining,
                actual_duration: 0.0,
                ended_at: None,
                status: SessionStatus::Active,
            });
        }
        self.active_segment = Some(ActiveSegment {
            id: Uuid::new_v4(),
            started_at: wall,
            remaining_at_start: remaining,
        });
    }

    pub fn pause(&mut self, remaining: Duration) -> Option<Segment> {
        let active = self.active_segment.take()?;
        let session = self.session.as_mut()?;
        let actual = (active.remaining_at_start - remaining.as_secs_f64())
            .clamp(0.0, active.remaining_at_start);
        if actual <= 0.0 {
            return None;
        }
        session.actual_duration += actual;
        Some(Segment {
            id: active.id,
            session_id: session.id,
            started_at: active.started_at,
            ended_at: active.started_at + actual,
            actual_duration: actual,
        })
    }

    pub fn finish(
        &mut self,
        remaining: Duration,
        wall: f64,
        completed: bool,
    ) -> (Option<Session>, Option<Segment>) {
        let segment = self.pause(remaining);
        let session = self.session.take().map(|mut session| {
            session.status = if completed {
                SessionStatus::Completed
            } else {
                SessionStatus::EndedEarly
            };
            let last = segment
                .as_ref()
                .map_or(session.started_at, |segment| segment.ended_at);
            session.ended_at = Some(if completed {
                segment
                    .as_ref()
                    .map_or(wall, |segment| segment.ended_at)
                    .max(session.started_at)
            } else {
                last.max(wall).max(session.started_at)
            });
            session
        });
        (session, segment)
    }
}

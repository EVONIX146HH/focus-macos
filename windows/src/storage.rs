use crate::analytics::{AnalyticsSegment, Range};
use crate::preferences::Preferences;
use crate::sessions::{
    ActiveSegment, HistoryEntry, Project, ProjectColor, Segment, Session, SessionStatus,
};
use crate::timer::Checkpoint;
use rusqlite::{params, types::Type, Connection, OptionalExtension, Row, Transaction};
use serde::{Deserialize, Serialize};
use std::{error::Error, io, path::Path, time::Duration};
use uuid::Uuid;

pub type Result<T> = std::result::Result<T, Box<dyn Error + Send + Sync>>;

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct StoredState {
    pub checkpoint: Checkpoint,
    #[serde(rename = "selectedProjectID", default)]
    pub selected_project_id: Option<Uuid>,
    #[serde(default)]
    pub active_session: Option<Session>,
    #[serde(default)]
    pub active_segment: Option<ActiveSegment>,
}

pub struct Store {
    connection: Connection,
}

fn id_text(id: Uuid) -> String {
    id.hyphenated().to_string().to_uppercase()
}

fn parse_id(text: String, column: usize) -> rusqlite::Result<Uuid> {
    Uuid::parse_str(&text).map_err(|error| {
        rusqlite::Error::FromSqlConversionFailure(column, Type::Text, Box::new(error))
    })
}

fn id(row: &Row, column: usize) -> rusqlite::Result<Uuid> {
    parse_id(row.get(column)?, column)
}

fn optional_id(row: &Row, column: usize) -> rusqlite::Result<Option<Uuid>> {
    row.get::<_, Option<String>>(column)?
        .map(|value| parse_id(value, column))
        .transpose()
}

impl Store {
    pub fn open(path: impl AsRef<Path>) -> Result<Self> {
        let connection = Connection::open(path)?;
        connection.busy_timeout(Duration::from_secs(1))?;
        connection.pragma_update(None, "foreign_keys", "ON")?;
        let mut store = Self { connection };
        store.migrate()?;
        // Platform-specific preferences leave the shared session schema at v2.
        store.connection.execute_batch(
            "CREATE TABLE IF NOT EXISTS windows_preferences (
            singleton INTEGER PRIMARY KEY CHECK(singleton = 1), payload BLOB NOT NULL
        );",
        )?;
        Ok(store)
    }

    pub fn memory() -> Result<Self> {
        Self::open(":memory:")
    }

    fn migrate(&mut self) -> Result<()> {
        let version: i32 = self
            .connection
            .pragma_query_value(None, "user_version", |row| row.get(0))?;
        if version == 2 {
            return Ok(());
        }
        let transaction = self.connection.transaction()?;
        match version {
            0 => transaction.execute_batch(
                "CREATE TABLE projects (
                    id TEXT PRIMARY KEY NOT NULL,
                    name TEXT NOT NULL CHECK(length(trim(name)) > 0),
                    color TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    archived_at REAL
                );
                CREATE TABLE sessions (
                    id TEXT PRIMARY KEY NOT NULL,
                    project_id TEXT REFERENCES projects(id),
                    started_at REAL NOT NULL,
                    ended_at REAL,
                    planned_duration REAL NOT NULL CHECK(planned_duration > 0),
                    actual_duration REAL NOT NULL CHECK(actual_duration >= 0),
                    status TEXT NOT NULL CHECK(status IN ('active', 'completed', 'endedEarly'))
                );
                CREATE TABLE session_segments (
                    id TEXT PRIMARY KEY NOT NULL,
                    session_id TEXT NOT NULL REFERENCES sessions(id),
                    started_at REAL NOT NULL,
                    ended_at REAL NOT NULL,
                    actual_duration REAL NOT NULL CHECK(actual_duration > 0)
                );
                CREATE TABLE timer_state (
                    singleton INTEGER PRIMARY KEY CHECK(singleton = 1),
                    payload BLOB NOT NULL
                );
                CREATE INDEX sessions_started_at ON sessions(started_at DESC);
                CREATE INDEX sessions_project ON sessions(project_id, started_at);
                CREATE INDEX segments_session ON session_segments(session_id, started_at);
                CREATE INDEX segments_ended_at ON session_segments(ended_at, started_at);")?,
            1 => transaction.execute_batch("CREATE INDEX IF NOT EXISTS segments_ended_at ON session_segments(ended_at, started_at);")?,
            _ => return Err(io::Error::other(format!("Unsupported database schema version {version}")).into()),
        }
        transaction.pragma_update(None, "user_version", 2)?;
        transaction.commit()?;
        Ok(())
    }

    pub fn projects(&self) -> Result<Vec<Project>> {
        let mut statement = self.connection.prepare(
            "SELECT id, name, color, created_at, archived_at FROM projects
             ORDER BY archived_at IS NOT NULL, name COLLATE NOCASE, created_at",
        )?;
        let rows = statement.query_map([], |row| {
            Ok(Project {
                id: id(row, 0)?,
                name: row.get(1)?,
                color: ProjectColor::from_key(&row.get::<_, String>(2)?),
                created_at: row.get(3)?,
                archived_at: row.get(4)?,
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn load_state(&self) -> Result<Option<StoredState>> {
        let payload: Option<Vec<u8>> = self
            .connection
            .query_row(
                "SELECT payload FROM timer_state WHERE singleton = 1",
                [],
                |row| row.get(0),
            )
            .optional()?;
        Ok(payload
            .map(|payload| serde_json::from_slice(&payload))
            .transpose()?)
    }

    pub fn load_preferences(&self) -> Result<Preferences> {
        let payload: Option<Vec<u8>> = self
            .connection
            .query_row(
                "SELECT payload FROM windows_preferences WHERE singleton = 1",
                [],
                |row| row.get(0),
            )
            .optional()?;
        Ok(payload
            .and_then(|payload| serde_json::from_slice::<Preferences>(&payload).ok())
            .unwrap_or_default()
            .normalized())
    }

    pub fn save_preferences(
        &mut self,
        preferences: &Preferences,
        state: Option<&StoredState>,
    ) -> Result<()> {
        let transaction = self.connection.transaction()?;
        transaction.execute(
            "INSERT INTO windows_preferences(singleton,payload) VALUES(1,?)
            ON CONFLICT(singleton) DO UPDATE SET payload = excluded.payload",
            [serde_json::to_vec(preferences)?],
        )?;
        if let Some(state) = state {
            Self::write_state(&transaction, state)?;
        }
        transaction.commit()?;
        Ok(())
    }

    fn write_state(transaction: &Transaction, state: &StoredState) -> Result<()> {
        transaction.execute(
            "INSERT INTO timer_state(singleton, payload) VALUES (1, ?)
             ON CONFLICT(singleton) DO UPDATE SET payload = excluded.payload",
            [serde_json::to_vec(state)?],
        )?;
        Ok(())
    }

    pub fn save_project(&mut self, project: &Project, state: Option<&StoredState>) -> Result<()> {
        let transaction = self.connection.transaction()?;
        transaction.execute(
            "INSERT INTO projects(id, name, color, created_at, archived_at) VALUES (?, ?, ?, ?, ?)
             ON CONFLICT(id) DO UPDATE SET name = excluded.name, color = excluded.color, archived_at = excluded.archived_at",
            params![id_text(project.id), project.name, project.color.key(), project.created_at, project.archived_at])?;
        if let Some(state) = state {
            Self::write_state(&transaction, state)?;
        }
        transaction.commit()?;
        Ok(())
    }

    /// Stable primary keys make the complete session/segment/checkpoint
    /// transaction safe to retry after an interrupted or failed write.
    pub fn save_timer(
        &mut self,
        state: &StoredState,
        session: Option<&Session>,
        segment: Option<&Segment>,
    ) -> Result<()> {
        let transaction = self.connection.transaction()?;
        if let Some(session) = session {
            transaction.execute(
                "INSERT INTO sessions(id, project_id, started_at, ended_at, planned_duration, actual_duration, status)
                 VALUES (?, ?, ?, ?, ?, ?, ?)
                 ON CONFLICT(id) DO UPDATE SET ended_at = excluded.ended_at,
                    actual_duration = excluded.actual_duration, status = excluded.status",
                params![id_text(session.id), session.project_id.map(id_text), session.started_at,
                    session.ended_at, session.planned_duration, session.actual_duration, session.status.key()])?;
        }
        if let Some(segment) = segment {
            transaction.execute(
                "INSERT INTO session_segments(id, session_id, started_at, ended_at, actual_duration)
                 VALUES (?, ?, ?, ?, ?) ON CONFLICT(id) DO NOTHING",
                params![id_text(segment.id), id_text(segment.session_id), segment.started_at, segment.ended_at, segment.actual_duration])?;
        }
        Self::write_state(&transaction, state)?;
        transaction.commit()?;
        Ok(())
    }

    pub fn history(&self, limit: usize) -> Result<Vec<HistoryEntry>> {
        let mut statement = self.connection.prepare(
            "SELECT s.id, s.project_id, s.started_at, s.ended_at, s.planned_duration, s.actual_duration,
                    s.status, p.name, p.color
             FROM sessions AS s LEFT JOIN projects AS p ON p.id = s.project_id
             WHERE s.status != 'active' AND s.actual_duration > 0
             ORDER BY s.started_at DESC, s.id DESC LIMIT ?")?;
        let rows = statement.query_map([limit.max(1).min(i64::MAX as usize) as i64], |row| {
            let status = SessionStatus::from_key(&row.get::<_, String>(6)?).ok_or_else(|| {
                rusqlite::Error::FromSqlConversionFailure(
                    6,
                    Type::Text,
                    Box::new(io::Error::other("Invalid session status")),
                )
            })?;
            Ok(HistoryEntry {
                session: Session {
                    id: id(row, 0)?,
                    project_id: optional_id(row, 1)?,
                    started_at: row.get(2)?,
                    ended_at: row.get(3)?,
                    planned_duration: row.get(4)?,
                    actual_duration: row.get(5)?,
                    status,
                },
                project_name: row.get(7)?,
                project_color: row
                    .get::<_, Option<String>>(8)?
                    .map(|color| ProjectColor::from_key(&color)),
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    pub fn segments(&self, session_id: Uuid) -> Result<Vec<Segment>> {
        let mut statement = self.connection.prepare(
            "SELECT id, started_at, ended_at, actual_duration FROM session_segments
             WHERE session_id = ? ORDER BY started_at, id",
        )?;
        let rows = statement.query_map([id_text(session_id)], |row| {
            Ok(Segment {
                id: id(row, 0)?,
                session_id,
                started_at: row.get(1)?,
                ended_at: row.get(2)?,
                actual_duration: row.get(3)?,
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// Fetch only confirmed focus segments which intersect the visible period or
    /// its annual heatmap. Active sessions contribute their already-saved segments.
    pub fn analytics_segments(&self, range: Range) -> Result<Vec<AnalyticsSegment>> {
        let mut statement = self.connection.prepare(
            "SELECT g.session_id, s.project_id, p.name, p.color,
                    g.started_at, g.ended_at, g.actual_duration
             FROM session_segments AS g
             JOIN sessions AS s ON s.id = g.session_id
             LEFT JOIN projects AS p ON p.id = s.project_id
             WHERE g.ended_at > ? AND g.started_at < ?
             ORDER BY g.started_at, g.id",
        )?;
        let rows = statement.query_map(params![range.start, range.end], |row| {
            Ok(AnalyticsSegment {
                session_id: id(row, 0)?,
                project_id: optional_id(row, 1)?,
                project_name: row.get(2)?,
                project_color: row
                    .get::<_, Option<String>>(3)?
                    .map(|color| ProjectColor::from_key(&color)),
                started_at: row.get(4)?,
                ended_at: row.get(5)?,
                actual_duration: row.get(6)?,
            })
        })?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }
}

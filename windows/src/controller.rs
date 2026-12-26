use crate::analytics::{AnalyticsSegment, Range};
use crate::preferences::{Notifications, Preferences};
use crate::sessions::{
    HistoryEntry, Project, ProjectColor, Segment, Session, SessionStatus, SessionTracker,
};
use crate::storage::{Result, Store, StoredState};
use crate::timer::{Phase, RunState, Snapshot, Timer};
use std::{io, time::Duration};
use uuid::Uuid;

struct PendingSave {
    state: StoredState,
    session: Option<Session>,
    segment: Option<Segment>,
}

/// One controller owns the clock state, project catalog and one SQLite connection.
/// The UI may read snapshots at any frequency; only transitions write to SQLite.
pub struct Controller {
    store: Store,
    timer: Timer,
    tracker: SessionTracker,
    projects: Vec<Project>,
    selected: Option<Uuid>,
    pending: Option<PendingSave>,
    history_revision: u64,
    analytics_revision: u64,
    preferences: Preferences,
    completion: Option<(Phase, Notifications)>,
}

impl Controller {
    pub fn new(mut store: Store) -> Result<Self> {
        let projects = store.projects()?;
        let preferences = store.load_preferences()?;
        let stored = store.load_state()?;
        let mut timer = match &stored {
            Some(state) => Timer::restore(state.checkpoint)
                .ok_or_else(|| io::Error::other("Invalid saved timer checkpoint"))?,
            None => Timer::new(preferences.intervals.configuration()),
        };
        timer.apply_configuration(preferences.intervals.configuration(), false);
        let initial = timer.snapshot(Duration::ZERO);
        let selected = stored
            .as_ref()
            .and_then(|state| state.selected_project_id)
            .filter(|id| {
                projects
                    .iter()
                    .any(|project| project.id == *id && !project.archived())
            });
        let session = stored
            .as_ref()
            .and_then(|state| state.active_session.clone());
        if let Some(session) = &session {
            if initial.phase != Phase::Focus
                || initial.state != RunState::Paused
                || session.status != SessionStatus::Active
                || session.project_id != selected
                || !session.planned_duration.is_finite()
                || session.planned_duration <= 0.0
                || !session.actual_duration.is_finite()
                || session.actual_duration < 0.0
            {
                return Err(io::Error::other("Inconsistent active focus checkpoint").into());
            }
        }
        // A crash cannot confirm any time after the last committed checkpoint.
        let tracker = SessionTracker {
            session,
            active_segment: None,
        };
        let normalized = StoredState {
            checkpoint: timer.checkpoint(Duration::ZERO),
            selected_project_id: selected,
            active_session: tracker.session.clone(),
            active_segment: None,
        };
        if stored.as_ref() != Some(&normalized) {
            store.save_timer(&normalized, tracker.session.as_ref(), None)?;
        }
        let mut controller = Self {
            store,
            timer,
            tracker,
            projects,
            selected,
            pending: None,
            history_revision: 0,
            analytics_revision: 0,
            preferences,
            completion: None,
        };
        controller.sort_projects();
        Ok(controller)
    }

    pub fn snapshot(&self, now: Duration) -> Snapshot {
        self.timer.snapshot(now)
    }
    pub fn projects(&self) -> &[Project] {
        &self.projects
    }
    pub fn selected_id(&self) -> Option<Uuid> {
        self.selected
    }
    pub fn selected_project(&self) -> Option<&Project> {
        self.projects
            .iter()
            .find(|project| Some(project.id) == self.selected)
    }
    pub fn has_pending_save(&self) -> bool {
        self.pending.is_some()
    }
    pub fn history_revision(&self) -> u64 {
        self.history_revision
    }
    pub fn history(&self, limit: usize) -> Result<Vec<HistoryEntry>> {
        self.store.history(limit)
    }
    pub fn analytics_revision(&self) -> u64 {
        self.analytics_revision
    }
    pub fn analytics_segments(&self, range: Range) -> Result<Vec<AnalyticsSegment>> {
        self.store.analytics_segments(range)
    }
    pub fn preferences(&self) -> &Preferences {
        &self.preferences
    }
    pub fn take_completion(&mut self) -> Option<(Phase, Notifications)> {
        self.completion.take()
    }

    pub fn update_preferences(
        &mut self,
        next: Preferences,
        now: Duration,
        wall: f64,
    ) -> Result<bool> {
        self.finish_if_due(now, wall)?;
        self.check_pending()?;
        let next = next.normalized();
        if next == self.preferences {
            return Ok(false);
        }
        let mut timer = self.timer.clone();
        let changed = timer.apply_configuration(next.intervals.configuration(), false);
        let state = changed.then(|| StoredState {
            checkpoint: timer.checkpoint(now),
            selected_project_id: self.selected,
            active_session: self.tracker.session.clone(),
            active_segment: self.tracker.active_segment.clone(),
        });
        self.store.save_preferences(&next, state.as_ref())?;
        self.timer = timer;
        self.preferences = next;
        Ok(true)
    }

    pub fn can_select_project(&self) -> bool {
        let state = self.timer.snapshot(Duration::ZERO);
        !self.has_pending_save()
            && (state.phase != Phase::Focus
                || state.state == RunState::Ready
                || self.tracker.session.is_none())
    }

    pub fn can_archive(&self, id: Uuid) -> bool {
        !self.has_pending_save()
            && self
                .tracker
                .session
                .as_ref()
                .and_then(|session| session.project_id)
                != Some(id)
    }

    fn check_pending(&self) -> Result<()> {
        if self.has_pending_save() {
            return Err(io::Error::other("A timer checkpoint is awaiting retry").into());
        }
        Ok(())
    }

    fn state(&self, now: Duration, selected: Option<Uuid>) -> StoredState {
        StoredState {
            checkpoint: self.timer.checkpoint(now),
            selected_project_id: selected,
            active_session: self.tracker.session.clone(),
            active_segment: self.tracker.active_segment.clone(),
        }
    }

    fn history_changed(&mut self, session: Option<&Session>) {
        if session.is_some_and(|session| {
            session.status != SessionStatus::Active && session.actual_duration > 0.0
        }) {
            self.history_revision = self.history_revision.wrapping_add(1);
        }
    }

    fn commit(
        &mut self,
        mut timer: Timer,
        mut tracker: SessionTracker,
        session: Option<Session>,
        segment: Option<Segment>,
        now: Duration,
    ) -> Result<()> {
        let before = self.timer.snapshot(now);
        let recalculate_break = before.phase == Phase::Focus
            && timer.snapshot(now).phase != Phase::Focus
            && before.state != RunState::Ready;
        timer.apply_configuration(
            self.preferences.intervals.configuration(),
            recalculate_break,
        );
        let mut state = StoredState {
            checkpoint: timer.checkpoint(now),
            selected_project_id: self.selected,
            active_session: tracker.session.clone(),
            active_segment: tracker.active_segment.clone(),
        };
        let result = self
            .store
            .save_timer(&state, session.as_ref(), segment.as_ref());
        if result.is_err() {
            // Stop the unsaved transition immediately and preserve stable IDs.
            if timer.snapshot(now).state == RunState::Running {
                tracker.pause(timer.remaining(now));
                timer.pause(now);
                state.checkpoint = timer.checkpoint(now);
                state.active_session = tracker.session.clone();
                state.active_segment = tracker.active_segment.clone();
            }
            self.pending = Some(PendingSave {
                state,
                session: tracker.session.clone().or(session),
                segment,
            });
        } else {
            self.history_changed(session.as_ref());
            if segment.is_some() {
                self.analytics_revision = self.analytics_revision.wrapping_add(1);
            }
        }
        self.timer = timer;
        self.tracker = tracker;
        result
    }

    pub fn retry_save(&mut self) -> Result<bool> {
        let Some(pending) = &self.pending else {
            return Ok(false);
        };
        self.store.save_timer(
            &pending.state,
            pending.session.as_ref(),
            pending.segment.as_ref(),
        )?;
        let pending = self.pending.take().expect("pending save is present");
        self.history_changed(pending.session.as_ref());
        if pending.segment.is_some() {
            self.analytics_revision = self.analytics_revision.wrapping_add(1);
        }
        Ok(true)
    }

    pub fn finish_if_due(&mut self, now: Duration, wall: f64) -> Result<bool> {
        if self.has_pending_save() {
            return Ok(false);
        }
        let phase = self.timer.snapshot(now).phase;
        let mut timer = self.timer.clone();
        if !timer.advance_if_finished(now) {
            return Ok(false);
        }
        let mut tracker = self.tracker.clone();
        let (session, segment) = tracker.finish(Duration::ZERO, wall, true);
        let result = self.commit(timer, tracker, session, segment, now);
        self.completion = Some((phase, self.preferences.notifications));
        result?;
        Ok(true)
    }

    pub fn toggle(&mut self, now: Duration, wall: f64) -> Result<bool> {
        self.check_pending()?;
        if self.finish_if_due(now, wall)? {
            return Ok(true);
        }
        let mut timer = self.timer.clone();
        let mut tracker = self.tracker.clone();
        let mut segment = None;
        let snapshot = timer.snapshot(now);
        if snapshot.state == RunState::Running {
            segment = tracker.pause(snapshot.remaining);
            timer.pause(now);
        } else {
            if snapshot.phase == Phase::Focus {
                tracker.begin(self.selected, snapshot.remaining, wall);
            }
            timer.start(now);
        }
        let session = tracker.session.clone();
        self.commit(timer, tracker, session, segment, now)?;
        Ok(true)
    }

    pub fn pause(&mut self, now: Duration, wall: f64) -> Result<bool> {
        if self.timer.snapshot(now).state != RunState::Running {
            return Ok(false);
        }
        self.toggle(now, wall)
    }

    pub fn reset(&mut self, now: Duration, wall: f64) -> Result<bool> {
        self.end_early(now, wall, false)
    }
    pub fn skip(&mut self, now: Duration, wall: f64) -> Result<bool> {
        self.end_early(now, wall, true)
    }

    fn end_early(&mut self, now: Duration, wall: f64, skip: bool) -> Result<bool> {
        self.check_pending()?;
        if self.finish_if_due(now, wall)? {
            return Ok(true);
        }
        let mut timer = self.timer.clone();
        let mut tracker = self.tracker.clone();
        let (session, segment) = tracker.finish(timer.remaining(now), wall, false);
        if skip {
            timer.skip();
        } else {
            timer.reset();
        }
        self.commit(timer, tracker, session, segment, now)?;
        Ok(true)
    }

    pub fn select_phase(&mut self, phase: Phase, now: Duration, wall: f64) -> Result<bool> {
        self.check_pending()?;
        if self.finish_if_due(now, wall)? {
            return Ok(true);
        }
        let mut timer = self.timer.clone();
        if !timer.select_phase(phase) {
            return Ok(false);
        }
        self.commit(timer, self.tracker.clone(), None, None, now)?;
        Ok(true)
    }

    pub fn prepare_to_quit(&mut self, now: Duration, wall: f64) -> Result<()> {
        let paused = self.pause(now, wall);
        if self.has_pending_save() {
            self.retry_save()?;
        } else {
            paused?;
        }
        Ok(())
    }

    pub fn select_project(&mut self, id: Option<Uuid>, now: Duration, wall: f64) -> Result<bool> {
        self.finish_if_due(now, wall)?;
        self.check_pending()?;
        if !self.can_select_project() || id == self.selected {
            return Ok(false);
        }
        if id.is_some_and(|id| {
            !self
                .projects
                .iter()
                .any(|project| project.id == id && !project.archived())
        }) {
            return Ok(false);
        }
        let state = self.state(now, id);
        self.store.save_timer(&state, None, None)?;
        self.selected = id;
        Ok(true)
    }

    pub fn create_project(
        &mut self,
        name: &str,
        color: ProjectColor,
        now: Duration,
        wall: f64,
    ) -> Result<Uuid> {
        self.finish_if_due(now, wall)?;
        self.check_pending()?;
        let name = Self::validated_name(name)?;
        let project = Project {
            id: Uuid::new_v4(),
            name,
            color,
            created_at: wall,
            archived_at: None,
        };
        let select = self.can_select_project();
        let state = select.then(|| self.state(now, Some(project.id)));
        self.store.save_project(&project, state.as_ref())?;
        let id = project.id;
        self.projects.push(project);
        if select {
            self.selected = Some(id);
        }
        self.sort_projects();
        self.analytics_revision = self.analytics_revision.wrapping_add(1);
        Ok(id)
    }

    pub fn edit_project(
        &mut self,
        id: Uuid,
        name: &str,
        color: ProjectColor,
        now: Duration,
        wall: f64,
    ) -> Result<bool> {
        self.finish_if_due(now, wall)?;
        self.check_pending()?;
        let name = Self::validated_name(name)?;
        let Some(mut project) = self
            .projects
            .iter()
            .find(|project| project.id == id)
            .cloned()
        else {
            return Ok(false);
        };
        project.name = name;
        project.color = color;
        self.save_project_change(project, self.selected, now)?;
        Ok(true)
    }

    pub fn set_archived(
        &mut self,
        id: Uuid,
        archived: bool,
        now: Duration,
        wall: f64,
    ) -> Result<bool> {
        self.finish_if_due(now, wall)?;
        self.check_pending()?;
        if archived && !self.can_archive(id) {
            return Ok(false);
        }
        let Some(mut project) = self
            .projects
            .iter()
            .find(|project| project.id == id)
            .cloned()
        else {
            return Ok(false);
        };
        if project.archived() == archived {
            return Ok(false);
        }
        project.archived_at = archived.then_some(wall);
        let selection = if archived && self.selected == Some(id) {
            None
        } else {
            self.selected
        };
        self.save_project_change(project, selection, now)?;
        Ok(true)
    }

    fn validated_name(name: &str) -> Result<String> {
        let name = name.trim();
        if name.is_empty() || name.contains('\0') {
            return Err(io::Error::other("Enter a project name").into());
        }
        Ok(name.to_owned())
    }

    fn save_project_change(
        &mut self,
        project: Project,
        selected: Option<Uuid>,
        now: Duration,
    ) -> Result<()> {
        let state = (selected != self.selected).then(|| self.state(now, selected));
        self.store.save_project(&project, state.as_ref())?;
        if let Some(existing) = self
            .projects
            .iter_mut()
            .find(|existing| existing.id == project.id)
        {
            *existing = project;
        }
        self.selected = selected;
        self.sort_projects();
        self.history_revision = self.history_revision.wrapping_add(1);
        self.analytics_revision = self.analytics_revision.wrapping_add(1);
        Ok(())
    }

    fn sort_projects(&mut self) {
        self.projects.sort_by(|left, right| {
            left.archived()
                .cmp(&right.archived())
                .then_with(|| left.name.to_lowercase().cmp(&right.name.to_lowercase()))
                .then_with(|| left.created_at.total_cmp(&right.created_at))
        });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::sessions::SessionStatus;
    use rusqlite::Connection;
    use std::path::PathBuf;

    const START: f64 = 1_700_000_000.0;
    fn sec(seconds: u64) -> Duration {
        Duration::from_secs(seconds)
    }
    fn wall(seconds: u64) -> f64 {
        START + seconds as f64
    }

    struct TempDb(PathBuf);
    impl TempDb {
        fn new() -> Self {
            Self(std::env::temp_dir().join(format!("luma-test-{}.sqlite3", Uuid::new_v4())))
        }
        fn open(&self) -> Store {
            Store::open(&self.0).unwrap()
        }
    }
    impl Drop for TempDb {
        fn drop(&mut self) {
            let _ = std::fs::remove_file(&self.0);
        }
    }

    #[test]
    fn completed_session_commits_exactly_once_and_ticks_do_not_write() {
        let mut controller = Controller::new(Store::memory().unwrap()).unwrap();
        let id = controller
            .create_project("Development", ProjectColor::Purple, sec(0), START)
            .unwrap();
        controller.toggle(sec(0), START).unwrap();
        assert_eq!(controller.snapshot(sec(10)).remaining, sec(1490));
        let stored = controller.store.load_state().unwrap().unwrap();
        assert_eq!(stored.checkpoint.remaining, sec(1500));
        assert_eq!(stored.active_session.unwrap().actual_duration, 0.0);
        assert!(controller.finish_if_due(sec(1503), wall(1503)).unwrap());
        assert!(!controller.finish_if_due(sec(1600), wall(1600)).unwrap());
        let history = controller.history(100).unwrap();
        assert_eq!(history.len(), 1);
        let session = &history[0].session;
        assert_eq!(session.project_id, Some(id));
        assert_eq!(session.status, SessionStatus::Completed);
        assert_eq!(session.actual_duration, 1500.0);
        assert_eq!(session.ended_at, Some(wall(1500)));
        assert_eq!(controller.store.segments(session.id).unwrap().len(), 1);
        assert_eq!(controller.snapshot(sec(1600)).phase, Phase::ShortBreak);
        assert!(controller
            .store
            .load_state()
            .unwrap()
            .unwrap()
            .active_session
            .is_none());
    }

    #[test]
    fn pause_breaks_and_project_lock_match_the_mac_behavior() {
        let mut controller = Controller::new(Store::memory().unwrap()).unwrap();
        let study = controller
            .create_project("Study", ProjectColor::Blue, sec(0), START)
            .unwrap();
        controller.toggle(sec(0), START).unwrap();
        let work = controller
            .create_project("Work", ProjectColor::Teal, sec(1), wall(1))
            .unwrap();
        assert!(!controller.can_select_project());
        assert!(!controller
            .select_project(Some(work), sec(1), wall(1))
            .unwrap());
        assert!(!controller
            .set_archived(study, true, sec(2), wall(2))
            .unwrap());
        controller.toggle(sec(60), wall(60)).unwrap();
        assert!(controller.history(100).unwrap().is_empty());
        assert!(!controller.can_select_project());
        controller.toggle(sec(500), wall(500)).unwrap();
        controller.skip(sec(530), wall(530)).unwrap();
        let history = controller.history(100).unwrap();
        assert_eq!(history.len(), 1);
        let record = &history[0].session;
        assert_eq!(record.project_id, Some(study));
        assert_eq!(record.status, SessionStatus::EndedEarly);
        assert_eq!(record.actual_duration, 90.0);
        assert_eq!(record.ended_at, Some(wall(530)));
        let segments = controller.store.segments(record.id).unwrap();
        assert_eq!(
            segments
                .iter()
                .map(|segment| segment.actual_duration)
                .collect::<Vec<_>>(),
            vec![60.0, 30.0]
        );
        assert_eq!(segments[1].started_at, wall(500));
        assert!(controller
            .select_project(Some(work), sec(531), wall(531))
            .unwrap());
        controller.toggle(sec(531), wall(531)).unwrap();
        controller.finish_if_due(sec(900), wall(900)).unwrap();
        assert_eq!(controller.history(100).unwrap().len(), 1);
    }

    #[test]
    fn unassigned_fractional_focus_is_recorded_on_reset() {
        let mut controller = Controller::new(Store::memory().unwrap()).unwrap();
        controller.toggle(sec(0), START).unwrap();
        controller
            .reset(Duration::from_millis(42_500), START + 42.5)
            .unwrap();
        let history = controller.history(100).unwrap();
        assert_eq!(history[0].session.project_id, None);
        assert_eq!(history[0].session.actual_duration, 42.5);
        assert_eq!(history[0].session.status, SessionStatus::EndedEarly);
        assert_eq!(controller.snapshot(sec(100)).state, RunState::Ready);
        assert_eq!(controller.snapshot(sec(100)).remaining, sec(1500));
    }

    #[test]
    fn interrupted_session_restores_paused_using_only_confirmed_segments() {
        let db = TempDb::new();
        let mut controller = Controller::new(db.open()).unwrap();
        controller.toggle(sec(0), START).unwrap();
        controller.toggle(sec(100), wall(100)).unwrap();
        controller.toggle(sec(500), wall(500)).unwrap();
        drop(controller);

        let mut restored = Controller::new(db.open()).unwrap();
        assert_eq!(restored.snapshot(sec(0)).state, RunState::Paused);
        assert_eq!(restored.snapshot(sec(0)).remaining, sec(1400));
        let stored = restored.store.load_state().unwrap().unwrap();
        assert_eq!(stored.active_session.unwrap().actual_duration, 100.0);
        assert!(stored.active_segment.is_none());
        restored.toggle(sec(0), wall(1000)).unwrap();
        restored.skip(sec(30), wall(1030)).unwrap();
        let history = restored.history(100).unwrap();
        assert_eq!(history[0].session.actual_duration, 130.0);
        assert_eq!(
            restored
                .store
                .segments(history[0].session.id)
                .unwrap()
                .len(),
            2
        );
    }

    #[test]
    fn project_rename_archive_and_restore_preserve_history_after_reopening() {
        let db = TempDb::new();
        let mut controller = Controller::new(db.open()).unwrap();
        let id = controller
            .create_project("Old name", ProjectColor::Purple, sec(0), START)
            .unwrap();
        controller.toggle(sec(0), START).unwrap();
        controller.skip(sec(120), wall(120)).unwrap();
        controller
            .edit_project(id, "New name", ProjectColor::Pink, sec(121), wall(121))
            .unwrap();
        controller
            .set_archived(id, true, sec(122), wall(122))
            .unwrap();
        assert_eq!(controller.selected_id(), None);
        drop(controller);
        let mut restored = Controller::new(db.open()).unwrap();
        let history = restored.history(100).unwrap();
        assert_eq!(history[0].session.project_id, Some(id));
        assert_eq!(history[0].project_name.as_deref(), Some("New name"));
        assert_eq!(history[0].project_color, Some(ProjectColor::Pink));
        assert!(restored.projects()[0].archived());
        assert_eq!(restored.selected_id(), None);
        restored.set_archived(id, false, sec(0), wall(200)).unwrap();
        assert!(!restored.projects()[0].archived());
    }

    #[test]
    fn failed_checkpoint_freezes_and_retry_is_idempotent() {
        let db = TempDb::new();
        let mut controller = Controller::new(db.open()).unwrap();
        controller.toggle(sec(0), START).unwrap();
        let blocker = Connection::open(&db.0).unwrap();
        blocker.execute_batch("BEGIN IMMEDIATE").unwrap();
        assert!(controller.skip(sec(25), wall(25)).is_err());
        assert!(controller.has_pending_save());
        assert_eq!(controller.snapshot(sec(25)).phase, Phase::ShortBreak);
        assert_eq!(controller.snapshot(sec(25)).state, RunState::Ready);
        assert!(controller.toggle(sec(26), wall(26)).is_err());
        blocker.execute_batch("COMMIT").unwrap();
        assert!(controller.retry_save().unwrap());
        assert!(!controller.retry_save().unwrap());
        let history = controller.history(100).unwrap();
        assert_eq!(history.len(), 1);
        assert_eq!(history[0].session.actual_duration, 25.0);
        assert_eq!(
            controller
                .store
                .segments(history[0].session.id)
                .unwrap()
                .len(),
            1
        );
    }

    #[test]
    fn quit_checkpoints_running_focus_without_ending_the_session() {
        let db = TempDb::new();
        let mut controller = Controller::new(db.open()).unwrap();
        controller.toggle(sec(0), START).unwrap();
        controller.prepare_to_quit(sec(30), wall(30)).unwrap();
        assert!(controller.history(100).unwrap().is_empty());
        drop(controller);
        let restored = Controller::new(db.open()).unwrap();
        assert_eq!(restored.snapshot(sec(0)).state, RunState::Paused);
        assert_eq!(restored.snapshot(sec(0)).remaining, sec(1470));
        assert_eq!(
            restored
                .store
                .load_state()
                .unwrap()
                .unwrap()
                .active_session
                .unwrap()
                .actual_duration,
            30.0
        );
    }

    #[test]
    fn schema_one_is_migrated_with_existing_project_preserved() {
        let db = TempDb::new();
        let mut controller = Controller::new(db.open()).unwrap();
        let id = controller
            .create_project("Existing", ProjectColor::Orange, sec(0), START)
            .unwrap();
        drop(controller);
        let connection = Connection::open(&db.0).unwrap();
        connection
            .execute_batch("DROP INDEX segments_ended_at; PRAGMA user_version = 1;")
            .unwrap();
        drop(connection);
        let restored = Controller::new(db.open()).unwrap();
        assert_eq!(restored.selected_id(), Some(id));
        assert_eq!(restored.projects()[0].name, "Existing");
        let connection = Connection::open(&db.0).unwrap();
        let version: i32 = connection
            .pragma_query_value(None, "user_version", |row| row.get(0))
            .unwrap();
        assert_eq!(version, 2);
        let index: String = connection
            .query_row(
                "SELECT name FROM sqlite_master WHERE name = 'segments_ended_at'",
                [],
                |row| row.get(0),
            )
            .unwrap();
        assert_eq!(index, "segments_ended_at");
    }

    #[test]
    fn reads_mac_style_checkpoint_json_without_losing_dates_or_ids() {
        let db = TempDb::new();
        let store = db.open();
        drop(store);
        let project_id = Uuid::new_v4().hyphenated().to_string().to_uppercase();
        let session_id = Uuid::new_v4().hyphenated().to_string().to_uppercase();
        let connection = Connection::open(&db.0).unwrap();
        connection
            .execute(
                "INSERT INTO projects(id,name,color,created_at) VALUES (?,'Mac project','teal',?)",
                rusqlite::params![project_id, START],
            )
            .unwrap();
        connection.execute("INSERT INTO sessions(id,project_id,started_at,planned_duration,actual_duration,status) VALUES (?,?,?,1500,60,'active')",
            rusqlite::params![session_id, project_id, START]).unwrap();
        let payload = serde_json::json!({
            "checkpoint": {"phase":"focus","state":"paused","remainingDuration":1440.0,
                "completedFocusSessions":0,"configuration":{"focusDuration":1500.0,"shortBreakDuration":300.0,"longBreakDuration":900.0,"focusSessionsPerCycle":4}},
            "selectedProjectID": project_id,
            "activeSession": {"id":session_id,"projectID":project_id,"startedAt":START-978_307_200.0,
                "plannedDuration":1500.0,"actualDuration":60.0,"status":"active"}
        });
        connection
            .execute(
                "INSERT INTO timer_state(singleton,payload) VALUES (1,?)",
                [serde_json::to_vec(&payload).unwrap()],
            )
            .unwrap();
        drop(connection);
        let mut controller = Controller::new(db.open()).unwrap();
        assert_eq!(controller.selected_project().unwrap().name, "Mac project");
        assert_eq!(controller.snapshot(sec(0)).remaining, sec(1440));
        controller.toggle(sec(0), wall(300)).unwrap();
        controller.skip(sec(10), wall(310)).unwrap();
        let history = controller.history(100).unwrap();
        assert_eq!(history.len(), 1);
        assert_eq!(history[0].session.started_at, START);
        assert_eq!(history[0].session.actual_duration, 70.0);
    }

    #[test]
    fn invalid_segment_rolls_back_session_and_retry_preserves_one_record() {
        let mut controller = Controller::new(Store::memory().unwrap()).unwrap();
        let state = controller.store.load_state().unwrap().unwrap();
        let session = Session {
            id: Uuid::new_v4(),
            project_id: None,
            started_at: START,
            planned_duration: 1500.0,
            actual_duration: 10.0,
            ended_at: Some(wall(10)),
            status: SessionStatus::EndedEarly,
        };
        let mut segment = Segment {
            id: Uuid::new_v4(),
            session_id: Uuid::new_v4(),
            started_at: START,
            ended_at: wall(10),
            actual_duration: 10.0,
        };
        assert!(controller
            .store
            .save_timer(&state, Some(&session), Some(&segment))
            .is_err());
        assert!(controller.history(100).unwrap().is_empty());
        assert_eq!(controller.store.load_state().unwrap().unwrap(), state);
        segment.session_id = session.id;
        controller
            .store
            .save_timer(&state, Some(&session), Some(&segment))
            .unwrap();
        controller
            .store
            .save_timer(&state, Some(&session), Some(&segment))
            .unwrap();
        assert_eq!(controller.history(100).unwrap().len(), 1);
        assert_eq!(controller.store.segments(session.id).unwrap().len(), 1);
    }

    #[test]
    fn analytics_query_includes_confirmed_paused_segments_but_never_display_ticks() {
        let mut controller = Controller::new(Store::memory().unwrap()).unwrap();
        let project = controller
            .create_project("Study", ProjectColor::Teal, sec(0), START)
            .unwrap();
        let revision = controller.analytics_revision();
        controller.toggle(sec(0), START).unwrap();
        let range = Range {
            start: START - 1.0,
            end: START + 3600.0,
        };
        assert_eq!(controller.snapshot(sec(90)).remaining, sec(1410));
        assert_eq!(controller.analytics_revision(), revision);
        assert!(controller.analytics_segments(range).unwrap().is_empty());
        controller.toggle(sec(90), wall(90)).unwrap();
        let segments = controller.analytics_segments(range).unwrap();
        assert_eq!(controller.analytics_revision(), revision + 1);
        assert_eq!(segments.len(), 1);
        assert_eq!(segments[0].actual_duration, 90.0);
        assert_eq!(segments[0].project_id, Some(project));
        assert!(controller.history(100).unwrap().is_empty());
        assert!(controller
            .analytics_segments(Range {
                start: wall(90),
                end: wall(200)
            })
            .unwrap()
            .is_empty());
        controller.toggle(sec(300), wall(300)).unwrap();
        controller.skip(sec(310), wall(310)).unwrap();
        assert_eq!(
            controller
                .analytics_segments(range)
                .unwrap()
                .iter()
                .map(|segment| segment.actual_duration)
                .sum::<f64>(),
            100.0
        );
        controller
            .edit_project(project, "Renamed", ProjectColor::Pink, sec(311), wall(311))
            .unwrap();
        controller
            .set_archived(project, true, sec(312), wall(312))
            .unwrap();
        let segments = controller.analytics_segments(range).unwrap();
        assert!(segments
            .iter()
            .all(|segment| segment.project_name.as_deref() == Some("Renamed")
                && segment.project_color == Some(ProjectColor::Pink)));
    }

    #[test]
    fn ready_preferences_apply_immediately_and_persist() {
        use crate::preferences::{Appearance, Language, Shortcut, Theme, MOD_CTRL, MOD_SHIFT};
        let db = TempDb::new();
        let mut controller = Controller::new(db.open()).unwrap();
        let mut prefs = controller.preferences().clone();
        prefs.intervals.focus_minutes = 50;
        prefs.intervals.short_break_minutes = 0;
        prefs.intervals.sessions_per_cycle = 30;
        prefs.theme = Theme::Prism;
        prefs.appearance = Appearance::Light;
        prefs.language = Language::Russian;
        prefs.notifications.enabled = true;
        prefs.notifications.break_finished = false;
        prefs.notifications.sound = false;
        let chord = Shortcut {
            key: b'P' as u32,
            modifiers: MOD_CTRL,
        };
        prefs.shortcuts[0] = Some(chord);
        prefs.shortcuts[1] = Some(chord);
        prefs.shortcuts[2] = Some(Shortcut {
            key: b'Q' as u32,
            modifiers: MOD_SHIFT,
        });
        assert!(controller.update_preferences(prefs, sec(0), START).unwrap());
        assert_eq!(controller.snapshot(sec(0)).time_text(), "50:00");
        assert_eq!(controller.snapshot(sec(0)).sessions_per_cycle, 20);
        assert_eq!(controller.preferences().intervals.short_break_minutes, 1);
        assert_eq!(controller.preferences().shortcuts[0], Some(chord));
        assert_eq!(controller.preferences().shortcuts[1], None);
        assert_eq!(controller.preferences().shortcuts[2], None);
        let expected = controller.preferences().clone();
        drop(controller);
        let restored = Controller::new(db.open()).unwrap();
        assert_eq!(restored.preferences(), &expected);
        assert_eq!(restored.snapshot(sec(0)).remaining, sec(3000));
    }

    #[test]
    fn changed_intervals_preserve_running_and_paused_focus_then_recalculate_cycle() {
        let db = TempDb::new();
        let mut controller = Controller::new(db.open()).unwrap();
        let mut prefs = controller.preferences().clone();
        prefs.intervals.focus_minutes = 1;
        controller.update_preferences(prefs, sec(0), START).unwrap();
        controller.toggle(sec(0), START).unwrap();
        let mut prefs = controller.preferences().clone();
        prefs.intervals.focus_minutes = 2;
        prefs.intervals.short_break_minutes = 3;
        prefs.intervals.long_break_minutes = 4;
        prefs.intervals.sessions_per_cycle = 1;
        controller
            .update_preferences(prefs, sec(10), wall(10))
            .unwrap();
        assert_eq!(controller.snapshot(sec(10)).duration, sec(60));
        assert_eq!(controller.snapshot(sec(10)).remaining, sec(50));
        controller.toggle(sec(20), wall(20)).unwrap();
        drop(controller);
        let mut restored = Controller::new(db.open()).unwrap();
        assert_eq!(restored.snapshot(sec(0)).state, RunState::Paused);
        assert_eq!(restored.snapshot(sec(0)).duration, sec(60));
        assert_eq!(restored.snapshot(sec(0)).remaining, sec(40));
        restored.toggle(sec(0), wall(100)).unwrap();
        assert!(restored.finish_if_due(sec(40), wall(140)).unwrap());
        let snapshot = restored.snapshot(sec(40));
        assert_eq!(snapshot.phase, Phase::LongBreak);
        assert_eq!(snapshot.duration, sec(240));
        assert_eq!(snapshot.sessions_per_cycle, 1);
        let history = restored.history(100).unwrap();
        assert_eq!(history[0].session.planned_duration, 60.0);
        assert_eq!(history[0].session.actual_duration, 60.0);
        assert_eq!(history[0].session.status, SessionStatus::Completed);
    }

    #[test]
    fn completion_events_are_once_only_and_independent_from_sound_and_banner_filters() {
        let mut controller = Controller::new(Store::memory().unwrap()).unwrap();
        let mut prefs = controller.preferences().clone();
        prefs.intervals.focus_minutes = 1;
        prefs.intervals.short_break_minutes = 1;
        prefs.notifications.enabled = true;
        prefs.notifications.break_finished = false;
        prefs.notifications.sound = true;
        controller.update_preferences(prefs, sec(0), START).unwrap();
        controller.toggle(sec(0), START).unwrap();
        controller.finish_if_due(sec(60), wall(60)).unwrap();
        let (phase, notifications) = controller.take_completion().unwrap();
        assert_eq!(phase, Phase::Focus);
        assert!(notifications.includes(phase));
        assert!(notifications.sound);
        assert!(!controller.finish_if_due(sec(61), wall(61)).unwrap());
        assert!(controller.take_completion().is_none());
        controller.toggle(sec(62), wall(62)).unwrap();
        controller.finish_if_due(sec(122), wall(122)).unwrap();
        let (phase, notifications) = controller.take_completion().unwrap();
        assert_eq!(phase, Phase::ShortBreak);
        assert!(!notifications.includes(phase));
        assert!(notifications.sound);
        controller.toggle(sec(123), wall(123)).unwrap();
        controller.reset(sec(130), wall(130)).unwrap();
        assert!(controller.take_completion().is_none());
        controller.skip(sec(131), wall(131)).unwrap();
        assert!(controller.take_completion().is_none());
    }

    #[test]
    fn failed_preferences_write_preserves_previous_configuration() {
        let db = TempDb::new();
        let mut controller = Controller::new(db.open()).unwrap();
        let old = controller.preferences().clone();
        let mut next = old.clone();
        next.intervals.focus_minutes = 75;
        let blocker = Connection::open(&db.0).unwrap();
        blocker.execute_batch("BEGIN IMMEDIATE").unwrap();
        assert!(controller
            .update_preferences(next.clone(), sec(0), START)
            .is_err());
        assert_eq!(controller.preferences(), &old);
        assert_eq!(controller.snapshot(sec(0)).duration, sec(1500));
        blocker.execute_batch("COMMIT").unwrap();
        controller
            .update_preferences(next, sec(1), wall(1))
            .unwrap();
        assert_eq!(controller.snapshot(sec(1)).duration, sec(4500));
        drop(controller);
        assert_eq!(
            Controller::new(db.open())
                .unwrap()
                .snapshot(sec(0))
                .duration,
            sec(4500)
        );
    }
}

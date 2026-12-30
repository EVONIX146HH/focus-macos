import Foundation
import Observation
import OSLog

@MainActor
@Observable
final class TimerController {
    private(set) var snapshot: TimerSnapshot
    private(set) var presentation: TimerPresentation
    private(set) var projects: [FocusProject]
    private(set) var tasks: [FocusTask]
    private(set) var selectedProjectID: UUID?
    private(set) var selectedTaskID: UUID?
    private(set) var historyRevision = 0
    private(set) var analyticsRevision = 0
    private(set) var storageError = false
    private(set) var hasPendingSave = false
    private(set) var canSelectProject = true

    @ObservationIgnored private let store: SQLiteStore
    @ObservationIgnored private var engine: TimerEngine
    @ObservationIgnored private var desiredConfiguration: TimerConfiguration
    @ObservationIgnored private var tracker: FocusSessionTracker
    @ObservationIgnored private let monotonicTime: () -> TimeInterval
    @ObservationIgnored private let wallTime: () -> Date
    @ObservationIgnored private let schedulesDisplayUpdates: Bool
    @ObservationIgnored private var displayTimer: Timer?
    @ObservationIgnored private var onSnapshotChange: ((TimerSnapshot) -> Void)?
    @ObservationIgnored private var onIntervalFinished: ((TimerPhase) -> Void)?
    @ObservationIgnored private var pendingSave: PendingSave?

    private static let legacyCheckpointKey = "timer.checkpoint.v1"
    private static let logger = Logger(subsystem: "io.github.ch3rusha.focus", category: "storage")

    private struct PendingSave {
        let state: StoredTimerState
        let session: FocusSession?
        let segment: FocusSegment?
    }

    init(
        store: SQLiteStore,
        defaults: UserDefaults? = .standard,
        configuration: TimerConfiguration = .standard,
        now: (() -> TimeInterval)? = nil,
        date: @escaping () -> Date = Date.init
    ) throws {
        self.store = store
        desiredConfiguration = configuration
        let origin = ContinuousClock.now
        monotonicTime = now ?? {
            let elapsed = origin.duration(to: ContinuousClock.now).components
            return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        }
        wallTime = date
        schedulesDisplayUpdates = now == nil
        let loadedProjects = try store.projects()
        projects = loadedProjects
        tasks = try store.tasks()

        let stored = try store.loadTimerState()
        let legacy = defaults?.data(forKey: Self.legacyCheckpointKey)
            .flatMap { try? JSONDecoder().decode(TimerCheckpoint.self, from: $0) }
        var checkpoint = stored?.checkpoint ?? legacy
        // Older app versions always used the original fixed duration settings.
        if checkpoint?.configuration == nil { checkpoint?.configuration = .standard }
        let engine = TimerEngine(configuration: configuration, checkpoint: checkpoint)
        self.engine = engine
        let initialSnapshot = engine.snapshot(at: 0)
        snapshot = initialSnapshot
        presentation = TimerPresentation(initialSnapshot)
        if let id = stored?.selectedProjectID,
           loadedProjects.contains(where: { $0.id == id && !$0.isArchived }) {
            selectedProjectID = id
        }

        if let session = stored?.activeSession,
           engine.phase != .focus || engine.state != .paused || session.status != .active || session.isFlow != (engine.mode == .flow) {
            throw SQLiteStoreError(message: "Inconsistent active focus checkpoint")
        }
        tracker = FocusSessionTracker(restoring: stored?.activeSession)
        let restoredTaskID = stored?.activeSession?.taskID ?? stored?.selectedTaskID
        if let id = restoredTaskID,
           tasks.contains(where: { $0.id == id && $0.projectID == selectedProjectID && !$0.isCompleted }) {
            selectedTaskID = id
        }
        sortProjects()
        sortTasks()
        updateProjectAvailability()

        // Migrate the previous UserDefaults checkpoint once, preserving its
        // remaining time but never attributing work that was not recorded.
        if stored == nil || stored?.checkpoint != engine.checkpoint(at: monotonicTime()) || stored?.selectedProjectID != selectedProjectID || stored?.selectedTaskID != selectedTaskID {
            try store.saveTimer(makeState(at: monotonicTime()), session: tracker.session)
        }
    }

    var activeProjects: [FocusProject] { projects.filter { !$0.isArchived } }
    var selectedProject: FocusProject? { projects.first { $0.id == selectedProjectID } }
    var selectedTask: FocusTask? { tasks.first { $0.id == selectedTaskID } }

    func tasks(for projectID: UUID) -> [FocusTask] { tasks.filter { $0.projectID == projectID } }

    func widgetState(at date: Date) -> WidgetTimerState {
        let now = monotonicTime()
        return WidgetTimerState(mode: engine.mode, phase: engine.phase, state: engine.state,
                                anchor: date, remaining: engine.remaining(at: now), elapsed: engine.elapsed(at: now),
                                duration: engine.configuration.duration(of: engine.phase),
                                project: selectedProject?.name, task: selectedTask?.name, canControl: !hasPendingSave)
    }

    func observeSnapshot(_ observer: @escaping (TimerSnapshot) -> Void) {
        onSnapshotChange = observer
        observer(snapshot)
    }

    func observeIntervalCompletion(_ observer: @escaping (TimerPhase) -> Void) {
        onIntervalFinished = observer
    }

    func updateConfiguration(_ configuration: TimerConfiguration) {
        guard configuration.isValid else { return }
        desiredConfiguration = configuration
        applyConfigurationIfReady()
    }

    private func applyConfigurationIfReady() {
        guard !hasPendingSave else { return }
        var next = engine
        guard next.applyConfiguration(desiredConfiguration) else { return }
        commit(next, tracker: tracker, session: nil, segment: nil, at: monotonicTime())
    }

    func toggle() {
        guard !hasPendingSave else { return }
        let now = monotonicTime()
        if finishIfDue(at: now) { return }

        var next = engine
        var nextTracker = tracker
        var segment: FocusSegment?
        if next.state == .running {
            segment = nextTracker.pause(elapsed: engine.elapsed(at: now))
            next.pause(at: now)
        } else {
            if next.phase == .focus {
                nextTracker.begin(
                    projectID: selectedProjectID, taskID: selectedTaskID, elapsed: next.elapsed(at: now),
                    plannedDuration: next.mode == .pomodoro ? next.remaining(at: now) : nil,
                    mode: next.mode, at: wallTime()
                )
            }
            next.start(at: now)
        }
        commit(next, tracker: nextTracker, session: nextTracker.session, segment: segment, at: now)
    }

    func reset() { endEarly(skip: false) }
    func skip() {
        if engine.mode == .flow { finishFlow() }
        else { endEarly(skip: true) }
    }

    func finishFlow() {
        guard engine.mode == .flow, engine.state != .ready, !hasPendingSave else { return }
        let now = monotonicTime()
        var next = engine
        var nextTracker = tracker
        let result = nextTracker.finish(elapsed: engine.elapsed(at: now), at: wallTime(), completed: true)
        next.reset()
        commit(next, tracker: nextTracker, session: result.session, segment: result.segment, at: now)
    }

    private func endEarly(skip: Bool) {
        guard !hasPendingSave else { return }
        let now = monotonicTime()
        if finishIfDue(at: now) { return }

        var next = engine
        var nextTracker = tracker
        let result = nextTracker.finish(elapsed: engine.elapsed(at: now), at: wallTime(), completed: false)
        if skip { next.skip() } else { next.reset() }
        commit(next, tracker: nextTracker, session: result.session, segment: result.segment, at: now)
    }

    func selectMode(_ mode: TimerMode) {
        guard !hasPendingSave else { return }
        var next = engine
        guard next.selectMode(mode) else { return }
        commit(next, tracker: tracker, session: nil, segment: nil, at: monotonicTime())
    }

    func selectPhase(_ phase: TimerPhase) {
        guard !hasPendingSave else { return }
        let now = monotonicTime()
        var next = engine
        guard next.selectPhase(phase) else { return }
        commit(next, tracker: tracker, session: nil, segment: nil, at: now)
    }

    func pauseForSystemSleep() {
        guard engine.state == .running else { return }
        toggle()
    }

    func refresh() {
        let now = monotonicTime()
        if !finishIfDue(at: now) { publish(at: now) }
    }

    @discardableResult
    private func finishIfDue(at now: TimeInterval) -> Bool {
        guard !hasPendingSave else { return false }
        let completedPhase = engine.phase
        var next = engine
        guard next.advanceIfFinished(at: now) else { return false }
        var nextTracker = tracker
        let result = nextTracker.finish(elapsed: engine.elapsed(at: now), at: wallTime(), completed: true)
        commit(next, tracker: nextTracker, session: result.session, segment: result.segment, at: now)
        onIntervalFinished?(completedPhase)
        return true
    }

    func selectProject(_ id: UUID?) {
        let now = monotonicTime()
        _ = finishIfDue(at: now)
        guard canSelectProject, id != selectedProjectID else { return }
        if let id, !activeProjects.contains(where: { $0.id == id }) { return }
        let state = makeState(at: now, selectedID: id, taskID: nil)
        do {
            try store.saveTimer(state)
            selectedProjectID = id
            selectedTaskID = nil
            storageError = false
        } catch { report(error) }
    }

    @discardableResult
    func createProject(name: String, color: ProjectColor) -> Bool {
        _ = finishIfDue(at: monotonicTime())
        guard !hasPendingSave else { return false }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        let project = FocusProject(
            id: UUID(), name: name, color: color, createdAt: wallTime(), archivedAt: nil
        )
        let select = canSelectProject
        do {
            try store.saveProject(
                project,
                state: select ? makeState(at: monotonicTime(), selectedID: project.id, taskID: nil) : nil
            )
            projects.append(project)
            sortProjects()
            if select {
                selectedProjectID = project.id
                selectedTaskID = nil
            }
            storageError = false
            return true
        } catch { report(error); return false }
    }

    @discardableResult
    func editProject(_ id: UUID, name: String, color: ProjectColor) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hasPendingSave, !name.isEmpty,
              var project = projects.first(where: { $0.id == id }) else { return false }
        project.name = name
        project.color = color
        return saveProjectChange(project, selectedID: selectedProjectID)
    }

    func canArchive(_ id: UUID) -> Bool {
        !hasPendingSave && tracker.session?.projectID != id
    }

    func setArchived(_ id: UUID, archived: Bool) {
        _ = finishIfDue(at: monotonicTime())
        guard !hasPendingSave, (!archived || canArchive(id)),
              var project = projects.first(where: { $0.id == id }),
              archived != project.isArchived else { return }
        project.archivedAt = archived ? wallTime() : nil
        let selection = archived && selectedProjectID == id ? nil : selectedProjectID
        _ = saveProjectChange(project, selectedID: selection)
    }

    private func saveProjectChange(_ project: FocusProject, selectedID: UUID?) -> Bool {
        do {
            try store.saveProject(
                project,
                state: selectedID != selectedProjectID ? makeState(at: monotonicTime(), selectedID: selectedID, taskID: nil) : nil
            )
            if let index = projects.firstIndex(where: { $0.id == project.id }) {
                projects[index] = project
            }
            if selectedID != selectedProjectID { selectedTaskID = nil }
            selectedProjectID = selectedID
            sortProjects()
            historyRevision += 1
            analyticsRevision += 1
            storageError = false
            return true
        } catch { report(error); return false }
    }

    private func sortProjects() {
        projects.sort {
            if $0.isArchived != $1.isArchived { return !$0.isArchived }
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.createdAt < $1.createdAt : order == .orderedAscending
        }
    }

    func selectTask(_ id: UUID?) {
        let now = monotonicTime()
        _ = finishIfDue(at: now)
        guard canSelectProject, id != selectedTaskID else { return }
        if let id, !tasks.contains(where: { $0.id == id && $0.projectID == selectedProjectID && !$0.isCompleted }) { return }
        do {
            try store.saveTimer(makeState(at: now, selectedID: selectedProjectID, taskID: id))
            selectedTaskID = id
            storageError = false
        } catch { report(error) }
    }

    @discardableResult
    func createTask(projectID: UUID, name: String) -> Bool {
        _ = finishIfDue(at: monotonicTime())
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hasPendingSave, !name.isEmpty, activeProjects.contains(where: { $0.id == projectID }) else { return false }
        let task = FocusTask(id: UUID(), projectID: projectID, name: name, createdAt: wallTime(), completedAt: nil)
        let select = canSelectProject && selectedProjectID == projectID
        do {
            try store.saveTask(task, state: select ? makeState(at: monotonicTime(), selectedID: projectID, taskID: task.id) : nil)
            tasks.append(task)
            sortTasks()
            if select { selectedTaskID = task.id }
            storageError = false
            return true
        } catch { report(error); return false }
    }

    @discardableResult
    func editTask(_ id: UUID, name: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !hasPendingSave, !name.isEmpty, var task = tasks.first(where: { $0.id == id }) else { return false }
        task.name = name
        return saveTaskChange(task, selectedID: selectedTaskID)
    }

    func canCompleteTask(_ id: UUID) -> Bool {
        !hasPendingSave && tracker.session?.taskID != id
    }

    func setTaskCompleted(_ id: UUID, completed: Bool) {
        _ = finishIfDue(at: monotonicTime())
        guard !hasPendingSave, (!completed || canCompleteTask(id)),
              var task = tasks.first(where: { $0.id == id }), completed != task.isCompleted else { return }
        task.completedAt = completed ? wallTime() : nil
        let selection = completed && selectedTaskID == id ? nil : selectedTaskID
        _ = saveTaskChange(task, selectedID: selection)
    }

    private func saveTaskChange(_ task: FocusTask, selectedID: UUID?) -> Bool {
        do {
            try store.saveTask(task, state: selectedID != selectedTaskID
                ? makeState(at: monotonicTime(), selectedID: selectedProjectID, taskID: selectedID) : nil)
            if let index = tasks.firstIndex(where: { $0.id == task.id }) { tasks[index] = task }
            selectedTaskID = selectedID
            sortTasks()
            historyRevision += 1
            analyticsRevision += 1
            storageError = false
            return true
        } catch { report(error); return false }
    }

    private func sortTasks() {
        tasks.sort {
            if $0.isCompleted != $1.isCompleted { return !$0.isCompleted }
            let order = $0.name.localizedCaseInsensitiveCompare($1.name)
            return order == .orderedSame ? $0.createdAt < $1.createdAt : order == .orderedAscending
        }
    }

    func history(limit: Int?, filter: AnalyticsFilter = .all) throws -> [HistoryEntry] {
        try store.history(limit: limit, filter: filter)
    }

    func createHistorySession(_ input: HistorySessionInput) throws {
        guard !hasPendingSave else { throw HistoryEditError.pendingSave }
        try store.createHistorySession(input, now: wallTime())
        historyRevision += 1
        analyticsRevision += 1
    }

    func editHistorySession(_ id: UUID, input: HistorySessionInput) throws {
        guard !hasPendingSave else { throw HistoryEditError.pendingSave }
        try store.editHistorySession(id, input: input, now: wallTime())
        historyRevision += 1
        analyticsRevision += 1
    }

    func deleteHistorySession(_ id: UUID) throws {
        guard !hasPendingSave else { throw HistoryEditError.pendingSave }
        try store.deleteHistorySession(id)
        historyRevision += 1
        analyticsRevision += 1
    }

    func analyticsSegments(in interval: DateInterval) throws -> [AnalyticsSegment] {
        try store.analyticsSegments(in: interval)
    }

    func dailyFocusTotals(filter: AnalyticsFilter, calendar: Calendar) throws -> [Date: TimeInterval] {
        try store.dailyFocusTotals(filter: filter, calendar: calendar)
    }

    func retrySave() {
        guard let pendingSave else { storageError = false; return }
        do {
            try store.saveTimer(pendingSave.state, session: pendingSave.session, segment: pendingSave.segment)
            publishSavedSession(pendingSave.session, segment: pendingSave.segment)
            self.pendingSave = nil
            hasPendingSave = false
            storageError = false
            updateProjectAvailability()
            applyConfigurationIfReady()
        } catch { report(error) }
    }

    /// The app can only quit after a current focus checkpoint has been persisted.
    func prepareToQuit() -> Bool {
        pauseForSystemSleep()
        if hasPendingSave { retrySave() }
        return !hasPendingSave
    }

    private func makeState(at now: TimeInterval) -> StoredTimerState {
        makeState(at: now, selectedID: selectedProjectID, taskID: selectedTaskID)
    }

    private func makeState(at now: TimeInterval, selectedID: UUID?, taskID: UUID?) -> StoredTimerState {
        StoredTimerState(
            checkpoint: engine.checkpoint(at: now), selectedProjectID: selectedID,
            activeSession: tracker.session, activeSegment: tracker.activeSegment, selectedTaskID: taskID
        )
    }

    private func commit(
        _ candidate: TimerEngine, tracker candidateTracker: FocusSessionTracker,
        session: FocusSession?, segment: FocusSegment?, at now: TimeInterval
    ) {
        var next = candidate
        let recalculateBreak = engine.phase == .focus && next.phase != .focus && engine.state != .ready
        _ = next.applyConfiguration(desiredConfiguration, recalculateBreak: recalculateBreak)
        var nextTracker = candidateTracker
        var state = StoredTimerState(
            checkpoint: next.checkpoint(at: now), selectedProjectID: selectedProjectID,
            activeSession: nextTracker.session, activeSegment: nextTracker.activeSegment, selectedTaskID: selectedTaskID
        )
        do {
            try store.saveTimer(state, session: session, segment: segment)
            publishSavedSession(session, segment: segment)
            storageError = false
        } catch {
            // Freeze an unsaved transition immediately. Retry the same IDs rather
            // than losing a completed interval or repeatedly writing on ticks.
            if next.state == .running {
                _ = nextTracker.pause(elapsed: next.elapsed(at: now))
                next.pause(at: now)
                state = StoredTimerState(
                    checkpoint: next.checkpoint(at: now), selectedProjectID: selectedProjectID,
                    activeSession: nextTracker.session, activeSegment: nextTracker.activeSegment, selectedTaskID: selectedTaskID
                )
            }
            pendingSave = PendingSave(state: state, session: nextTracker.session ?? session, segment: segment)
            hasPendingSave = true
            report(error)
        }
        engine = next
        tracker = nextTracker
        updateProjectAvailability()
        publish(at: now)
        updateDisplayTimer()
    }

    private func publishSavedSession(_ session: FocusSession?, segment: FocusSegment?) {
        let isFinalized = session.map { $0.status != .active && $0.actualDuration > 0 } ?? false
        if segment != nil || isFinalized { analyticsRevision += 1 }
        if isFinalized { historyRevision += 1 }
    }

    private func updateProjectAvailability() {
        let next = !hasPendingSave && (engine.phase != .focus || engine.state == .ready || tracker.session == nil)
        if canSelectProject != next { canSelectProject = next }
    }

    private func report(_ error: Error) {
        Self.logger.error("SQLite operation failed: \(error.localizedDescription, privacy: .private)")
        storageError = true
    }

    private func publish(at now: TimeInterval) {
        let next = engine.snapshot(at: now)
        guard next != snapshot else { return }
        snapshot = next
        let nextPresentation = TimerPresentation(next)
        if nextPresentation != presentation { presentation = nextPresentation }
        onSnapshotChange?(next)
    }

    private func updateDisplayTimer() {
        guard schedulesDisplayUpdates else { return }
        if engine.state == .running {
            guard displayTimer == nil else { return }
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.refresh()
                }
            }
            timer.tolerance = 0.1
            RunLoop.main.add(timer, forMode: .common)
            displayTimer = timer
        } else {
            displayTimer?.invalidate()
            displayTimer = nil
        }
    }
}

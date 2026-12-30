import SwiftUI
import UniformTypeIdentifiers

struct HistoryView: View {
    let timer: TimerController
    let language: LanguageSettings
    let preferences: PreferencesStore
    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var records: [HistoryEntry] = []
    @State private var limit = 100
    @State private var filter: AnalyticsFilter = .all
    @State private var loadFailed = false
    @State private var editor: HistoryEditorSelection?
    @State private var deletingRecord: HistoryEntry?
    @State private var actionError: String?

    private var locale: Locale { Locale(identifier: language.selection.localization) }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 8) {
                Text(language.text("history.title"))
                    .font(.system(size: 23, weight: .semibold))
                Text(language.text("history.savedCount", records.count))
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, 4)
                Spacer(minLength: 12)
                filterMenu
                Menu {
                    Button(language.text("export.historyCSV"), action: exportHistory)
                } label: {
                    WorkspaceControlIcon(symbol: "square.and.arrow.up")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help(language.text("export.title"))
                .accessibilityLabel(language.text("export.title"))
                .disabled(loadFailed)
                Button {
                    editor = HistoryEditorSelection(record: nil)
                } label: {
                    Label(language.text("history.add"), systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .disabled(timer.hasPendingSave)
            }
            .controlSize(.regular)
            .padding(20)

            if let actionError {
                HStack {
                    Label(actionError, systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(language.text("common.dismiss")) { self.actionError = nil }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
            }

            if loadFailed {
                ContentUnavailableView {
                    Label(language.text("storage.error"), systemImage: "exclamationmark.triangle")
                } actions: {
                    Button(language.text("storage.retry"), action: reload)
                }
            } else if records.isEmpty {
                ContentUnavailableView {
                    Label(language.text("history.empty"), systemImage: "clock")
                } description: {
                    Text(language.text("history.empty.detail"))
                }
            } else {
                List {
                    ForEach(records) { record in
                        row(record)
                    }
                    if records.count == limit {
                        Button(language.text("history.more")) {
                            limit += 100
                            reload()
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .padding(.vertical, 8)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(minWidth: 450, minHeight: 340)
        .background(theme.palette(dark: colorScheme == .dark).background)
        .onAppear(perform: reload)
        .onChange(of: timer.historyRevision) { _, _ in reload() }
        .onChange(of: filter) { _, _ in
            limit = 100
            reload()
        }
        .sheet(item: $editor) { selection in
            HistorySessionEditor(timer: timer, language: language, record: selection.record,
                                 defaultMinutes: preferences.value.intervals.focusMinutes)
        }
        .alert(language.text("history.delete.title"), isPresented: Binding(
            get: { deletingRecord != nil },
            set: { if !$0 { deletingRecord = nil } }
        ), presenting: deletingRecord) { record in
            Button(language.text("history.delete"), role: .destructive) { delete(record) }
            Button(language.text("common.cancel"), role: .cancel) {}
        } message: { _ in
            Text(language.text("history.delete.detail"))
        }
    }

    private var filterTitle: String {
        switch filter {
        case .all: language.text("analytics.allProjects")
        case .unassigned: language.text("project.none")
        case let .project(id): timer.projects.first { $0.id == id }?.name ?? language.text("project.none")
        case let .task(id): timer.tasks.first { $0.id == id }?.name ?? language.text("task.none")
        }
    }

    private var filterMenu: some View {
        Menu {
            filterOption(language.text("analytics.allProjects"), value: .all)
            filterOption(language.text("project.none"), value: .unassigned)
            ForEach(timer.projects) { project in
                let tasks = timer.tasks(for: project.id)
                if tasks.isEmpty {
                    filterOption(project.name, value: .project(project.id))
                } else {
                    Menu(project.name) {
                        filterOption(language.text("export.allTasks"), value: .project(project.id))
                        ForEach(tasks) { task in
                            filterOption(task.name, value: .task(task.id))
                        }
                    }
                }
            }
        } label: {
            Label(filterTitle, systemImage: "line.3.horizontal.decrease")
                .lineLimit(1)
        }
        .frame(width: 160, alignment: .trailing)
        .help(filterTitle)
        .accessibilityLabel(language.text("export.filter"))
    }

    private func filterOption(_ name: String, value: AnalyticsFilter) -> some View {
        Button { filter = value } label: {
            if filter == value { Label(name, systemImage: "checkmark") }
            else { Text(name) }
        }
    }

    private func exportHistory() {
        do {
            let records = try timer.history(limit: nil, filter: filter)
            let data = ExportService.historyCSV(records, calendar: .current)
            ExportPresentation.save(data, type: .commaSeparatedText, filename: "Luma-history.csv", language: language)
        } catch { ExportPresentation.showError(language: language) }
    }

    private func row(_ record: HistoryEntry) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(record.projectColor?.swatch ?? Color.secondary.opacity(0.5))
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(record.projectName ?? language.text("project.none"))
                        .font(.body.weight(.medium))
                    if let taskName = record.taskName {
                        Text("·").foregroundStyle(.secondary)
                        Text(taskName).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Text(record.session.startedAt.formatted(
                    .dateTime.day().month(.abbreviated).year().hour().minute().locale(locale)
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(language.duration(record.session.actualDuration))
                    .font(.body.weight(.semibold).monospacedDigit())
                HStack(spacing: 5) {
                    if record.session.isFlow {
                        Text(language.text("mode.flow"))
                        Text("·")
                    }
                    Text(language.text(record.session.status == .completed ? "history.completed" : "history.endedEarly"))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Button {
                    editor = HistoryEditorSelection(record: record)
                } label: {
                    WorkspaceControlIcon(symbol: "pencil")
                        .frame(width: 24, height: 24)
                }
                .help(language.text("history.edit"))
                .accessibilityLabel(language.text("history.edit"))
                Button {
                    deletingRecord = record
                } label: {
                    WorkspaceControlIcon(symbol: "trash")
                        .frame(width: 24, height: 24)
                }
                .help(language.text("history.delete"))
                .accessibilityLabel(language.text("history.delete"))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .disabled(timer.hasPendingSave)
        }
        .padding(.vertical, 5)
    }

    private func delete(_ record: HistoryEntry) {
        do {
            try timer.deleteHistorySession(record.id)
            actionError = nil
        } catch {
            actionError = language.text((error as? HistoryEditError)?.localizationKey ?? "storage.error")
        }
    }

    private func reload() {
        do {
            records = try timer.history(limit: limit, filter: filter)
            loadFailed = false
        } catch { loadFailed = true }
    }
}

private struct HistoryEditorSelection: Identifiable {
    let id = UUID()
    let record: HistoryEntry?
}

private struct HistorySessionEditor: View {
    let timer: TimerController
    let language: LanguageSettings
    let record: HistoryEntry?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.lumaTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @State private var projectID: UUID?
    @State private var taskID: UUID?
    @State private var startedAt: Date
    @State private var minutes: String
    @State private var seconds: String
    @State private var saveError: String?
    private let initialSeconds: Double
    private var palette: LumaPalette { theme.palette(dark: colorScheme == .dark) }

    init(timer: TimerController, language: LanguageSettings, record: HistoryEntry?, defaultMinutes: Int) {
        self.timer = timer
        self.language = language
        self.record = record
        let duration = record?.session.actualDuration ?? Double(defaultMinutes * 60)
        let wholeSeconds = max(1, duration.rounded(.down))
        initialSeconds = wholeSeconds
        _projectID = State(initialValue: record?.session.projectID)
        _taskID = State(initialValue: record?.session.taskID)
        _startedAt = State(initialValue: record?.session.startedAt ?? Date().addingTimeInterval(-duration))
        _minutes = State(initialValue: String(Int(wholeSeconds / 60)))
        _seconds = State(initialValue: String(Int(wholeSeconds.truncatingRemainder(dividingBy: 60))))
    }

    private var duration: TimeInterval? {
        guard let minute = Int(minutes.trimmingCharacters(in: .whitespaces)), minute >= 0,
              let second = Int(seconds.trimmingCharacters(in: .whitespaces)), (0...59).contains(second) else { return nil }
        let value = Double(minute) * 60 + Double(second)
        guard value > 0 else { return nil }
        // Keep subsecond timer precision if the displayed duration was left unchanged.
        if let record, value == initialSeconds { return record.session.actualDuration }
        return value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(language.text(record == nil ? "history.add" : "history.edit"))
                .font(.title2.weight(.semibold))

            VStack(spacing: 0) {
                LabeledContent(language.text("history.project")) {
                    Picker("", selection: Binding(
                        get: { projectID },
                        set: { next in
                            if next != projectID { taskID = nil }
                            projectID = next
                        }
                    )) {
                        Text(language.text("project.none")).tag(nil as UUID?)
                        ForEach(timer.projects) { project in
                            Text(project.isArchived ? language.text("history.archivedProject", project.name) : project.name)
                                .tag(Optional(project.id))
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel(language.text("history.project"))
                }
                .padding(.vertical, 11)
                Rectangle().fill(palette.border).frame(height: 1)

                if let projectID {
                    LabeledContent(language.text("task.title")) {
                        Picker("", selection: $taskID) {
                            Text(language.text("task.none")).tag(nil as UUID?)
                            ForEach(timer.tasks(for: projectID)) { task in
                                Text(task.isCompleted ? language.text("task.completedName", task.name) : task.name)
                                    .tag(Optional(task.id))
                            }
                        }
                        .labelsHidden()
                        .accessibilityLabel(language.text("task.title"))
                    }
                    .padding(.vertical, 11)
                    Rectangle().fill(palette.border).frame(height: 1)
                }

                LabeledContent(language.text("history.startedAt")) {
                    DatePicker("", selection: $startedAt, displayedComponents: [.date, .hourAndMinute])
                        .labelsHidden()
                        .accessibilityLabel(language.text("history.startedAt"))
                }
                .padding(.vertical, 11)
                Rectangle().fill(palette.border).frame(height: 1)

                LabeledContent(language.text("history.focusDuration")) {
                    HStack(spacing: 8) {
                        TextField("", text: $minutes)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 65)
                            .accessibilityLabel(language.text("settings.minutes"))
                        Text(language.text("settings.minutes")).foregroundStyle(.secondary)
                        TextField("", text: $seconds)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 44)
                            .accessibilityLabel(language.text("history.seconds"))
                        Text(language.text("history.seconds")).foregroundStyle(.secondary)
                    }
                    .monospacedDigit()
                }
                .padding(.vertical, 11)
            }
            .labeledContentStyle(LumaLabelStyle())
            .padding(.horizontal, 15)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 13))
            .overlay {
                RoundedRectangle(cornerRadius: 13).strokeBorder(palette.border, lineWidth: 1)
            }

            if let record, let duration, duration != record.session.actualDuration {
                Text(language.text("history.durationCorrection"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let saveError {
                Label(saveError, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(language.text("common.cancel")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(language.text("project.save"), action: save)
                    .keyboardShortcut(.defaultAction)
                    .disabled(duration == nil || timer.hasPendingSave)
            }
        }
        .padding(20)
        .frame(width: 465)
        .background(palette.background)
        .environment(\.locale, Locale(identifier: language.selection.localization))
    }

    private func save() {
        guard let duration else { return }
        let input = HistorySessionInput(projectID: projectID, startedAt: startedAt, duration: duration, taskID: taskID)
        do {
            if let record {
                try timer.editHistorySession(record.id, input: input)
            } else {
                try timer.createHistorySession(input)
            }
            dismiss()
        } catch {
            saveError = language.text((error as? HistoryEditError)?.localizationKey ?? "storage.error")
        }
    }
}

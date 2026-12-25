import SwiftUI

struct HistoryView: View {
    let timer: TimerController
    let language: LanguageSettings
    @State private var records: [HistoryEntry] = []
    @State private var limit = 100
    @State private var loadFailed = false

    private var locale: Locale { Locale(identifier: language.selection.localization) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(language.text("history.title"))
                    .font(.system(size: 23, weight: .semibold))
                Spacer()
                Text(language.text("history.savedCount", records.count))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(20)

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
            }
        }
        .frame(minWidth: 450, minHeight: 340)
        .background(.background)
        .onAppear(perform: reload)
        .onChange(of: timer.historyRevision) { _, _ in reload() }
    }

    private func row(_ record: HistoryEntry) -> some View {
        HStack(spacing: 12) {
            Circle()
                .fill(record.projectColor?.swatch ?? Color.secondary.opacity(0.5))
                .frame(width: 9, height: 9)

            VStack(alignment: .leading, spacing: 4) {
                Text(record.projectName ?? language.text("project.none"))
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                Text(record.session.startedAt.formatted(
                    .dateTime.day().month(.abbreviated).year().hour().minute().locale(locale)
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 4) {
                Text(duration(record.session.actualDuration))
                    .font(.body.weight(.semibold).monospacedDigit())
                Text(language.text(record.session.status == .completed ? "history.completed" : "history.endedEarly"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 5)
    }

    private func duration(_ duration: TimeInterval) -> String {
        let seconds = Int(duration)
        if seconds == 0 { return language.text("history.lessThanSecond") }
        if seconds >= 3600 {
            return language.text("history.duration.hours", seconds / 3600, seconds % 3600 / 60)
        }
        if seconds >= 60 {
            return language.text("history.duration.minutes", seconds / 60, seconds % 60)
        }
        return language.text("history.duration.seconds", seconds)
    }

    private func reload() {
        do {
            records = try timer.history(limit: limit)
            loadFailed = false
        } catch { loadFailed = true }
    }
}

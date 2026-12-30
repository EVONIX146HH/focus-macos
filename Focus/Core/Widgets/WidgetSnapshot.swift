import Foundation
import Darwin

struct WidgetTimerState: Codable, Equatable, Sendable {
    let mode: TimerMode
    let phase: TimerPhase
    let state: TimerRunState
    let anchor: Date
    let remaining: TimeInterval
    let elapsed: TimeInterval
    let duration: TimeInterval
    let project: String?
    let task: String?
    let canControl: Bool

    var countdownEnd: Date? {
        state == .running && mode == .pomodoro ? anchor.addingTimeInterval(remaining) : nil
    }

    var flowStart: Date? {
        state == .running && mode == .flow ? anchor.addingTimeInterval(-elapsed) : nil
    }

    func seconds(at date: Date) -> TimeInterval {
        let passed = state == .running ? max(0, date.timeIntervalSince(anchor)) : 0
        return mode == .flow ? elapsed + passed : max(0, remaining - passed)
    }

    func progress(at date: Date) -> Double {
        guard mode == .pomodoro, duration > 0 else { return 0 }
        return min(1, max(0, 1 - seconds(at: date) / duration))
    }

    func hasExpired(at date: Date) -> Bool {
        countdownEnd.map { date >= $0 } ?? false
    }

    func matchesControlState(_ other: Self) -> Bool {
        guard mode == other.mode, phase == other.phase, state == other.state,
              project == other.project, task == other.task, duration == other.duration,
              canControl == other.canControl else { return false }
        if state == .running {
            let ownAnchor = mode == .flow ? flowStart : countdownEnd
            let otherAnchor = mode == .flow ? other.flowStart : other.countdownEnd
            guard let ownAnchor, let otherAnchor else { return false }
            return abs(ownAnchor.timeIntervalSince(otherAnchor)) < 1
        }
        return abs(remaining - other.remaining) < 1 && abs(elapsed - other.elapsed) < 1
    }

    func permits(_ action: WidgetTimerAction, at date: Date) -> Bool {
        guard canControl, !hasExpired(at: date) else { return false }
        switch action {
        case .start: return state != .running
        case .pause: return state == .running
        case .skip: return mode == .pomodoro && state != .ready
        case .finish: return mode == .flow && state != .ready
        }
    }
}

struct WidgetActivityDay: Codable, Equatable, Sendable {
    let date: Date
    let duration: TimeInterval
}

struct WidgetProductivity: Codable, Equatable, Sendable {
    let day: Date
    let days: [WidgetActivityDay]
    let sessionCount: Int
    let currentStreak: Int
    let lastActiveDay: Date?

    func duration(at date: Date, calendar: Calendar) -> TimeInterval {
        days.first { calendar.isDate($0.date, inSameDayAs: date) }?.duration ?? 0
    }

    func sessionCount(at date: Date, calendar: Calendar) -> Int {
        calendar.isDate(day, inSameDayAs: date) ? sessionCount : 0
    }

    func streak(at date: Date, calendar: Calendar) -> Int {
        guard let lastActiveDay, let yesterday = calendar.date(byAdding: .day, value: -1, to: date) else { return 0 }
        return calendar.isDate(lastActiveDay, inSameDayAs: date) || calendar.isDate(lastActiveDay, inSameDayAs: yesterday)
            ? currentStreak : 0
    }

    func recentDays(at date: Date, calendar: Calendar) -> [WidgetActivityDay] {
        let today = calendar.startOfDay(for: date)
        return (-6...0).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: today) else { return nil }
            return WidgetActivityDay(date: day, duration: duration(at: day, calendar: calendar))
        }
    }
}

struct LumaWidgetSnapshot: Codable, Equatable, Sendable {
    let timer: WidgetTimerState
    let productivity: WidgetProductivity?
    let dailyGoal: TimeInterval
    let theme: LumaTheme
    let appearance: LumaAppearance
    let language: String
    let controlToken: UUID
}

enum WidgetTimerAction: String, Sendable {
    case start, pause, skip, finish
}

enum WidgetRoute: Equatable, Sendable {
    case timer, analytics
    case control(WidgetTimerAction, UUID)

    private static let scheme = "luma-focus-widget"

    var url: URL {
        var components = URLComponents()
        components.scheme = Self.scheme
        switch self {
        case .timer: components.host = "timer"
        case .analytics: components.host = "analytics"
        case let .control(action, token):
            components.host = "control"
            components.path = "/" + action.rawValue
            components.queryItems = [URLQueryItem(name: "token", value: token.uuidString)]
        }
        return components.url!
    }

    init?(url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme == Self.scheme, components.user == nil, components.password == nil,
              components.port == nil, components.fragment == nil else { return nil }
        switch components.host {
        case "timer" where components.path.isEmpty && components.query == nil: self = .timer
        case "analytics" where components.path.isEmpty && components.query == nil: self = .analytics
        case "control":
            guard let action = WidgetTimerAction(rawValue: String(components.path.dropFirst())),
                  components.path == "/" + action.rawValue,
                  let queries = components.queryItems, queries.count == 1, queries[0].name == "token",
                  let value = queries[0].value, let token = UUID(uuidString: value) else { return nil }
            self = .control(action, token)
        default: return nil
        }
    }
}

/// The widget is sandboxed and has read-only access to this snapshot directory.
/// The SQLite database and preferences stay in their existing locations.
enum WidgetSnapshotStore {
    static let directory: URL = {
        // A sandboxed extension's NSHomeDirectory can be its container. The
        // account's actual home is needed for the narrowly scoped entitlement.
        let home = getpwuid(getuid()).map { String(cString: $0.pointee.pw_dir) }
            ?? FileManager.default.homeDirectoryForCurrentUser.path
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/Focus/WidgetData", isDirectory: true)
    }()

    static let file = directory.appendingPathComponent("snapshot.json")

    static func read(from url: URL = file) -> LumaWidgetSnapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(LumaWidgetSnapshot.self, from: data)
    }

    static func write(_ snapshot: LumaWidgetSnapshot, to url: URL = file) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(snapshot).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

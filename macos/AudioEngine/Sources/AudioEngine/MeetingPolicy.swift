import Foundation

public struct CalendarEventSnapshot: Equatable, Sendable {
    public let id: String
    public let title: String
    public let startDate: Date
    public let endDate: Date
    public let isAllDay: Bool
    public let isDeclined: Bool
    public let isFree: Bool
    public let calendarID: String

    public init(
        id: String,
        title: String,
        startDate: Date,
        endDate: Date,
        isAllDay: Bool = false,
        isDeclined: Bool = false,
        isFree: Bool = false,
        calendarID: String = "default"
    ) {
        self.id = id
        self.title = title
        self.startDate = startDate
        self.endDate = endDate
        self.isAllDay = isAllDay
        self.isDeclined = isDeclined
        self.isFree = isFree
        self.calendarID = calendarID
    }
}

public struct MeetingPolicyConfig: Equatable, Sendable {
    public var enabled: Bool
    public var ignoreAllDay: Bool
    public var ignoreDeclined: Bool
    public var treatFreeAsNotMeeting: Bool
    /// Empty set means all calendars are included.
    public var selectedCalendarIDs: Set<String>

    public init(
        enabled: Bool = false,
        ignoreAllDay: Bool = true,
        ignoreDeclined: Bool = true,
        treatFreeAsNotMeeting: Bool = true,
        selectedCalendarIDs: Set<String> = []
    ) {
        self.enabled = enabled
        self.ignoreAllDay = ignoreAllDay
        self.ignoreDeclined = ignoreDeclined
        self.treatFreeAsNotMeeting = treatFreeAsNotMeeting
        self.selectedCalendarIDs = selectedCalendarIDs
    }
}

public enum MeetingMode: Equatable, Sendable {
    case free
    case inMeeting(title: String)
    case preMeetingWarning(title: String, minutesUntil: Int)
    case postMeetingRecap(completedCount: Int, pendingCount: Int)
    case betweenMeetings(nextTitle: String, minutesUntil: Int)
    case backToBack(currentTitle: String, nextTitle: String)

    public var isQuiet: Bool {
        switch self {
        case .inMeeting, .backToBack: return true
        default: return false
        }
    }

    public var shortLabel: String {
        switch self {
        case .free: return "FREE"
        case .inMeeting: return "IN MEETING"
        case .preMeetingWarning(_, let mins): return "MEETING IN \(mins)M"
        case .postMeetingRecap: return "MEETING RECAP"
        case .betweenMeetings(_, let mins): return "BETWEEN (\(mins)M)"
        case .backToBack: return "BACK-TO-BACK"
        }
    }
}

/// Pure, deterministic meeting policy engine.
public enum MeetingPolicy {
    public static func evaluate(
        now: Date,
        events: [CalendarEventSnapshot],
        isInCall: Bool,
        hasRunningAgents: Bool,
        pendingCount: Int,
        completedDuringMeeting: Int,
        config: MeetingPolicyConfig
    ) -> MeetingMode {
        // Active mic call ALWAYS puts us in quiet meeting mode even if Calendar is off or has no event.
        if isInCall {
            let activeTitle = filteredEvents(events, config: config)
                .first { $0.startDate <= now && now < $0.endDate }?.title ?? "Active call"
            return .inMeeting(title: activeTitle)
        }

        guard config.enabled else { return .free }

        let relevant = filteredEvents(events, config: config)
            .sorted { $0.startDate < $1.startDate }

        let active = relevant.filter { $0.startDate <= now && now < $0.endDate }
        let upcoming = relevant.filter { $0.startDate > now }
        let recentlyEnded = relevant.filter { $0.endDate <= now && now.timeIntervalSince($0.endDate) <= 120 }

        if let current = active.first {
            // Check for back-to-back: another event starting within 2 minutes of current.endDate (or overlapping & ending later)
            if let next = relevant.first(where: {
                $0.id != current.id &&
                $0.endDate > current.endDate &&
                $0.startDate <= current.endDate.addingTimeInterval(120) &&
                $0.startDate >= current.startDate
            }) {
                return .backToBack(currentTitle: current.title, nextTitle: next.title)
            }
            return .inMeeting(title: current.title)
        }

        if !recentlyEnded.isEmpty && (completedDuringMeeting > 0 || pendingCount > 0) {
            return .postMeetingRecap(completedCount: completedDuringMeeting, pendingCount: pendingCount)
        }

        if let next = upcoming.first {
            let untilSec = next.startDate.timeIntervalSince(now)
            let untilMin = max(1, Int((untilSec / 60.0).rounded(.up)))
            let endedWithin10m = relevant.contains { $0.endDate <= now && now.timeIntervalSince($0.endDate) <= 600 }
            if endedWithin10m && untilSec <= 600 {
                return .betweenMeetings(nextTitle: next.title, minutesUntil: untilMin)
            }
            if untilSec <= 300 && hasRunningAgents {
                return .preMeetingWarning(title: next.title, minutesUntil: untilMin)
            }
        }

        return .free
    }

    public static func filteredEvents(_ events: [CalendarEventSnapshot], config: MeetingPolicyConfig) -> [CalendarEventSnapshot] {
        events.filter { ev in
            if ev.endDate <= ev.startDate { return false }
            if config.ignoreAllDay && ev.isAllDay { return false }
            if config.ignoreDeclined && ev.isDeclined { return false }
            if config.treatFreeAsNotMeeting && ev.isFree { return false }
            if !config.selectedCalendarIDs.isEmpty && !config.selectedCalendarIDs.contains(ev.calendarID) {
                return false
            }
            return true
        }
    }
}

import Foundation
import EventKit
import AudioEngine

public struct CalendarChoice: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
}

/// Local-only EventKit calendar monitor.
/// Never requests Calendar permission until the user explicitly turns on `MEETING AWARE`.
/// Keeps today's (+ early tomorrow's) events in memory only; never writes events to disk.
@MainActor
public final class CalendarMonitor {
    private let store = EKEventStore()
    private var refreshTimer: Timer?
    private var changeObserver: NSObjectProtocol?

    public private(set) var isAuthorized: Bool = false
    public private(set) var availableCalendars: [CalendarChoice] = []
    public private(set) var cachedEvents: [CalendarEventSnapshot] = []
    public var onEventsUpdated: (([CalendarEventSnapshot], [CalendarChoice]) -> Void)?

    public init() {
        let status = EKEventStore.authorizationStatus(for: .event)
        self.isAuthorized = (status == .fullAccess)
    }

    public func requestAccessAndStart() async -> Bool {
        let current = EKEventStore.authorizationStatus(for: .event)
        if current == .fullAccess {
            isAuthorized = true
            startObserving()
            refreshEvents()
            return true
        }
        do {
            let granted = try await store.requestFullAccessToEvents()
            isAuthorized = granted
            if granted {
                startObserving()
                refreshEvents()
            }
            return granted
        } catch {
            isAuthorized = false
            return false
        }
    }

    public func stop() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        if let obs = changeObserver {
            NotificationCenter.default.removeObserver(obs)
            changeObserver = nil
        }
        cachedEvents = []
    }

    private func startObserving() {
        if changeObserver == nil {
            changeObserver = NotificationCenter.default.addObserver(
                forName: .EKEventStoreChanged,
                object: store,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshEvents()
                }
            }
        }
        if refreshTimer == nil {
            refreshTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    self?.refreshEvents()
                }
            }
        }
    }

    public func refreshEvents(now: Date = Date()) {
        guard isAuthorized else { return }
        let calendars = store.calendars(for: .event)
        availableCalendars = calendars.map { CalendarChoice(id: $0.calendarIdentifier, title: $0.title) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }

        let cal = Calendar.current
        let start = cal.startOfDay(for: now)
        let end = cal.date(byAdding: .hour, value: 30, to: start) ?? now.addingTimeInterval(30 * 3600)
        let pred = store.predicateForEvents(withStart: start, end: end, calendars: calendars)
        let ekEvents = store.events(matching: pred)

        cachedEvents = ekEvents.compactMap { ev in
            guard let s = ev.startDate, let e = ev.endDate else { return nil }
            let declined = ev.attendees?.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) ?? false
            let isFree = (ev.availability == .free)
            return CalendarEventSnapshot(
                id: ev.eventIdentifier ?? UUID().uuidString,
                title: ev.title ?? "Meeting",
                startDate: s,
                endDate: e,
                isAllDay: ev.isAllDay,
                isDeclined: declined,
                isFree: isFree,
                calendarID: ev.calendar?.calendarIdentifier ?? "default"
            )
        }
        onEventsUpdated?(cachedEvents, availableCalendars)
    }
}

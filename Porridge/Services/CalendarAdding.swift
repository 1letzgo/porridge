import EventKit
import Foundation
import SwiftData

/// What the app may do with the calendar for "Add All to Calendar" (iPhone, iPad). Only ever asked for as
/// "add events only" (write-only); full access is the one Today may have asked for, never asked for here.
enum CalendarAddAccess: Equatable {
    /// Full access (asked for by Today): the calendars can be listed and read, so one can be picked and
    /// appointments already in it are skipped.
    case full
    /// Add events only: the app writes into the system's default calendar and can read nothing.
    case writeOnly
    /// Not asked yet: "Add to Calendar" asks for write-only access first.
    case notDetermined
    /// Turned down or restricted: only Settings can change it; the single sheet per appointment still works.
    case denied

    static var current: CalendarAddAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .full
        case .writeOnly: .writeOnly
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    /// The calendar can be chosen (and read for appointments already there).
    var canChooseCalendar: Bool { self == .full }
}

/// A calendar to add to, as the sheet lists it.
struct CalendarChoice: Identifiable, Hashable {
    let id: String
    let title: String
    /// "#1BADF8", for the dot.
    let color: String?
}

/// Writes the appointments into a calendar. Behind a protocol so that tests use a stand-in and no real calendar is
/// ever written by a test.
@MainActor
protocol CalendarEventWriter {
    /// The writable calendars and the default one's id; nil when they cannot be read (write-only access).
    func calendars() -> (all: [CalendarChoice], defaultID: String?)?
    /// The keys (`SummaryEvents.key`) of the given appointments that the calendar already has (same start, same
    /// title); nil when the calendar cannot be read.
    func existing(_ events: [EventSuggestion], in calendarID: String?) -> Set<String>?
    /// Adds all of them in one go, or none: an error leaves the calendar as it was.
    func add(events: [EventSuggestion], to calendarID: String?) throws
}

/// "Add All to Calendar": what is written after the user's OK in the sheet, and what is then marked as added.
@MainActor
enum CalendarAdding {
    struct Outcome: Equatable {
        /// Written now.
        var added: [EventSuggestion]
        /// Already in the calendar (full access only): not written again.
        var alreadyThere: [EventSuggestion]

        /// "3 added", "3 added, 2 already in your calendar".
        var message: String {
            let addedText = added.count == 1 ? String(localized: "1 appointment added") : String(localized: "\(added.count) appointments added")
            guard !alreadyThere.isEmpty else { return addedText }
            return String(localized: "\(addedText), \(alreadyThere.count) already in your calendar")
        }
    }

    enum Failure: LocalizedError, Equatable {
        /// Access was turned down: Settings.
        case denied
        case writing(String)

        var errorDescription: String? {
            switch self {
            case .denied: String(localized: "Porridge may not add events to your calendar. You can allow it in Settings.")
            case .writing(let message): String(localized: "The appointments could not be added. Nothing was changed. (\(message))")
            }
        }
    }

    /// The appointments chosen in the sheet, in their order.
    static func chosen(_ events: [EventSuggestion], deselected: Set<String>) -> [EventSuggestion] {
        events.filter { !deselected.contains($0.key) }
    }

    /// Writes the chosen ones: with full access those already in the calendar are skipped; with write-only access
    /// the calendar is the default one (`calendarID` is ignored) and nothing can be checked. Throws before writing
    /// anything when access is missing.
    static func add(_ events: [EventSuggestion], to calendarID: String?, access: CalendarAddAccess, writer: CalendarEventWriter) throws -> Outcome {
        switch access {
        case .denied, .notDetermined: throw Failure.denied
        case .full, .writeOnly: break
        }
        let target = access.canChooseCalendar ? calendarID : nil
        let there = access.canChooseCalendar ? (writer.existing(events, in: target) ?? []) : []
        let toWrite = events.filter { !there.contains($0.key) }
        if !toWrite.isEmpty {
            do {
                try writer.add(events: toWrite, to: target)
            } catch {
                throw Failure.writing(error.localizedDescription)
            }
        }
        return Outcome(added: toWrite, alreadyThere: events.filter { there.contains($0.key) })
    }

    /// After writing: what was written and what was already there are not offered again. Nothing else changes.
    static func mark(_ outcome: Outcome, on note: Note, in context: ModelContext?) {
        SummaryEvents.mark(outcome.added + outcome.alreadyThere, SummaryEvents.added, on: note, in: context)
    }
}

/// The real writer: the system's event store.
@MainActor
final class EventStoreWriter: CalendarEventWriter {
    private let store: EKEventStore

    init(store: EKEventStore = EKEventStore()) {
        self.store = store
    }

    /// Asks for write-only access ("add events only") when it was never asked; never for full access.
    func requestWriteOnlyAccess() async -> CalendarAddAccess {
        guard CalendarAddAccess.current == .notDetermined else { return CalendarAddAccess.current }
        _ = try? await store.requestWriteOnlyAccessToEvents()
        return CalendarAddAccess.current
    }

    func calendars() -> (all: [CalendarChoice], defaultID: String?)? {
        guard CalendarAddAccess.current == .full else { return nil }
        let all = store.calendars(for: .event).filter(\.allowsContentModifications).map {
            CalendarChoice(id: $0.calendarIdentifier, title: $0.title, color: $0.cgColor.flatMap(Self.hex))
        }
        return (all, store.defaultCalendarForNewEvents?.calendarIdentifier)
    }

    func existing(_ events: [EventSuggestion], in calendarID: String?) -> Set<String>? {
        guard CalendarAddAccess.current == .full, let first = events.map(\.start).min(), let last = events.map(\.end).max() else { return nil }
        let calendar = calendarID.flatMap(store.calendar(withIdentifier:)) ?? store.defaultCalendarForNewEvents
        let predicate = store.predicateForEvents(withStart: first.addingTimeInterval(-86400), end: last.addingTimeInterval(86400), calendars: calendar.map { [$0] })
        let there = store.events(matching: predicate)
        return Set(events.filter { event in
            there.contains { $0.startDate == event.start && TodoSuggestions.key($0.title ?? "") == TodoSuggestions.key(event.title) }
        }.map(\.key))
    }

    func add(events: [EventSuggestion], to calendarID: String?) throws {
        let calendar = calendarID.flatMap(store.calendar(withIdentifier:)) ?? store.defaultCalendarForNewEvents
        do {
            for suggestion in events {
                let event = EKEvent(eventStore: store)
                event.title = suggestion.title
                event.isAllDay = suggestion.isAllDay
                event.startDate = suggestion.start
                // All day: EventKit's end is the last day, not the day after.
                event.endDate = suggestion.isAllDay ? suggestion.lastDay() : suggestion.end
                event.location = suggestion.location
                event.notes = suggestion.notes
                event.calendar = calendar
                try store.save(event, span: .thisEvent, commit: false)
            }
            try store.commit()
        } catch {
            // Nothing half done: what was saved but not committed is thrown away.
            store.reset()
            throw error
        }
    }

    private static func hex(_ color: CGColor) -> String? {
        guard let c = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components, c.count >= 3 else { return nil }
        return String(format: "#%02X%02X%02X", Int(c[0] * 255), Int(c[1] * 255), Int(c[2] * 255))
    }
}

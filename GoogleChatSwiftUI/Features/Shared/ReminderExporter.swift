import AppKit
import EventKit
import Observation
import OSLog

/// Turns a message into a reminder in Apple Reminders.
///
/// The reminder carries a `gchat://` link back to the message — see
/// ``IncomingLink/appURL(forWebURL:)`` — so following it from Reminders opens the message
/// in this app rather than in a browser tab.
///
/// Which list it lands in is a setting (``AppSettingsKey/remindersListID``). An empty
/// setting, or one naming a list that has since been deleted, means the list Reminders
/// itself treats as the default, so a reminder is never lost to a stale choice.
@MainActor
@Observable
final class ReminderExporter {
    static let shared = ReminderExporter()

    /// A list a reminder can be added to, as the Settings picker shows it.
    struct ReminderList: Identifiable, Hashable {
        let id: String
        let title: String
        /// The account the list lives in — iCloud, Exchange, On My Mac — which is what
        /// tells two lists of the same name apart.
        let account: String
    }

    enum ExportError: LocalizedError {
        case accessDenied
        case noList

        var errorDescription: String? {
            switch self {
            case .accessDenied:
                "Google Chat isn't allowed to use Reminders. Turn it on in System Settings › Privacy & Security › Reminders."
            case .noList:
                "There is no Reminders list to add to. Create one in Reminders, or pick one in Settings."
            }
        }
    }

    private static let logger = AppLog.logger("Reminders")
    private let store = EKEventStore()

    private(set) var authorization: EKAuthorizationStatus
    private(set) var lists: [ReminderList] = []
    /// The list Reminders adds to when none is chosen, for labelling that option.
    private(set) var defaultListTitle: String?

    @ObservationIgnored private var changeObserver: NSObjectProtocol?

    private init() {
        authorization = EKEventStore.authorizationStatus(for: .reminder)
        reloadLists()
        // Lists added, renamed or removed in Reminders while Settings is open.
        changeObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: store,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reloadLists() }
        }
    }

    var hasAccess: Bool { authorization == .fullAccess }

    /// Asks for access the first time; afterwards the system answers with the stored
    /// choice and shows nothing, which is why a denial is sent to System Settings instead.
    @discardableResult
    func requestAccess() async -> Bool {
        do {
            _ = try await store.requestFullAccessToReminders()
        } catch {
            Self.logger.error("Reminders access request failed: \(error.localizedDescription)")
        }
        authorization = EKEventStore.authorizationStatus(for: .reminder)
        reloadLists()
        return hasAccess
    }

    /// Picks up a change made in System Settings since the app last looked.
    func refreshAuthorization() {
        let current = EKEventStore.authorizationStatus(for: .reminder)
        guard current != authorization else { return }
        authorization = current
        reloadLists()
    }

    func openPrivacySettings() {
        if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders"
        ) {
            NSWorkspace.shared.open(url)
        }
    }

    func reloadLists() {
        guard hasAccess else {
            lists = []
            defaultListTitle = nil
            return
        }
        lists = store.calendars(for: .reminder)
            .filter(\.allowsContentModifications)
            .map { ReminderList(id: $0.calendarIdentifier, title: $0.title, account: $0.source.title) }
            .sorted { ($0.account, $0.title) < ($1.account, $1.title) }
        defaultListTitle = store.defaultCalendarForNewReminders()?.title
    }

    /// Adds a reminder and returns the name of the list it went into.
    func addReminder(title: String, notes: String?, url: URL?) async throws -> String {
        if !hasAccess {
            guard await requestAccess() else { throw ExportError.accessDenied }
        }

        let chosenID = UserDefaults.standard.string(forKey: AppSettingsKey.remindersListID) ?? ""
        let calendar = (chosenID.isEmpty ? nil : store.calendar(withIdentifier: chosenID))
            .flatMap { $0.allowsContentModifications ? $0 : nil }
            ?? store.defaultCalendarForNewReminders()
        guard let calendar else { throw ExportError.noList }

        let reminder = EKReminder(eventStore: store)
        reminder.calendar = calendar
        reminder.title = title
        reminder.notes = notes
        reminder.url = url
        try store.save(reminder, commit: true)
        return calendar.title
    }
}


import EventKit
import SwiftUI

/// `UserDefaults` keys shared between the scenes that read them and the Settings
/// window that writes them.
enum AppSettingsKey {
    static let showMenuBarIcon = "showMenuBarIcon"
    /// The `calendarIdentifier` of the Reminders list "Add to Reminders" adds to. Empty
    /// means whichever list Reminders itself uses by default.
    static let remindersListID = "remindersListID"
}

/// The app's Settings window (⌘,).
///
/// This is the way back once the menu-bar icon is hidden: with the icon gone, the
/// menu it carries is gone too, so the toggle cannot live only there.
struct SettingsView: View {
    @AppStorage(AppSettingsKey.showMenuBarIcon) private var showMenuBarIcon = true

    var body: some View {
        Form {
            Section {
                Toggle("Show icon in menu bar", isOn: $showMenuBarIcon)
                Text("The icon lists conversations with unread messages.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            RemindersSettingsSection()
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Where "Add to Reminders" puts a message.
///
/// The list picker needs access to Reminders before it has anything to show, so until
/// then the section offers to ask for it — or, once refused, says where to turn it on,
/// since the system will not ask a second time.
private struct RemindersSettingsSection: View {
    @AppStorage(AppSettingsKey.remindersListID) private var listID = ""
    @State private var exporter = ReminderExporter.shared

    var body: some View {
        Section("Reminders") {
            switch exporter.authorization {
            case .fullAccess:
                Picker("Add messages to", selection: $listID) {
                    Text(defaultLabel).tag("")
                    // A list that was chosen and has since been deleted: shown as such
                    // rather than leaving the picker with no matching row.
                    if !listID.isEmpty, !exporter.lists.contains(where: { $0.id == listID }) {
                        Text("Missing list — using the default").tag(listID)
                    }
                    ForEach(groupedAccounts, id: \.self) { account in
                        Section(account) {
                            ForEach(exporter.lists.filter { $0.account == account }) { list in
                                Text(list.title).tag(list.id)
                            }
                        }
                    }
                }
                Text("Right-click a message and choose Add to Reminders. The reminder links back to the message in this app.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

            case .notDetermined:
                LabeledContent("Access to Reminders") {
                    Button("Allow…") { Task { await exporter.requestAccess() } }
                }
                Text("Needed to add messages to a Reminders list.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

            default:
                LabeledContent("Access to Reminders") {
                    Button("Open System Settings") { exporter.openPrivacySettings() }
                }
                Text("Google Chat isn't allowed to use Reminders. Turn it on under Privacy & Security › Reminders.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        // Access may have been granted in System Settings while this window was away.
        .onAppear { exporter.refreshAuthorization() }
    }

    private var defaultLabel: String {
        if let title = exporter.defaultListTitle { return "Default list (\(title))" }
        return "Default list"
    }

    private var groupedAccounts: [String] {
        var seen = Set<String>()
        return exporter.lists.map(\.account).filter { seen.insert($0).inserted }
    }
}

import AppKit
import SwiftUI

@main
struct CairnApp: App {
    @State private var model = AppModel()
    @Environment(\.openWindow) private var openWindow

    init() {
        NotificationDelegate.shared.configure()
    }

    /// Add Session and Push Deadline from a behind alert work without opening the item.
    /// A push that arrives earlier waits in the delegate, and one before the library opens waits in the model.
    private func connectBehindAlertActions() {
        let model = model
        NotificationDelegate.shared.setPushDeadlineHandler { itemID in
            model.pushDeadlineFromBehindAlert(itemID: itemID)
        }
        NotificationDelegate.shared.setAddSessionHandler { itemID in
            model.addSessionFromBehindAlert(itemID: itemID)
        }
    }

    var body: some Scene {
        Window("Cairn", id: "main") {
            RootView(model: model)
                .frame(minWidth: 760, minHeight: 500)
                .onAppear {
                    connectBehindAlertActions()
                    model.updateLoginItem()
                    NotificationDelegate.shared.setOpenItemHandler { itemID in
                        openWindow(id: "main")
                        NSApp.activate(ignoringOtherApps: true)
                        model.openItem(id: itemID)
                    }
                }
                .onOpenURL { url in
                    model.handleIncomingURL(url)
                }
        }
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About Cairn") {
                    openWindow(id: "about")
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("Add Item…") {
                    model.openAddSheet()
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(model.phase == .opening)
                Button("Pick for Me…") {
                    model.showingMoodSheet = true
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(model.phase == .opening)
            }
            CommandGroup(replacing: .importExport) {
                Button("Import Goodreads CSV…") {
                    model.promptAndImportGoodreadsCSV()
                }
                .disabled(model.phase == .opening || model.isImporting)

                Button("Import IMDb CSVs…") {
                    model.promptAndImportIMDbCSVs()
                }
                .disabled(model.phase == .opening || model.isImporting)

                Button("Open Import Review List…") {
                    model.openPendingReviewList()
                }
                .disabled(model.phase == .opening || model.pendingReviewLists.isEmpty)
            }
            CommandGroup(after: .sidebar) {
                Divider()
                Button("Refresh Library") {
                    model.refresh()
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }

        Window("About Cairn", id: "about") {
            AboutView()
        }
        .windowResizability(.contentSize)

        Settings {
            SettingsView(model: model)
        }

        MenuBarExtra(isInserted: Binding(
            get: { model.showTodayInMenuBar },
            set: { model.showTodayInMenuBar = $0 }
        )) {
            TodayPanel(model: model)
        } label: {
            TodayMenuBarIcon(needsAttention: model.today.attentionCount > 0)
        }
        .menuBarExtraStyle(.window)
    }
}

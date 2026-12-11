import SwiftUI

@main
struct CairniPhoneApp: App {
    @State private var model: PhoneLibraryModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let model = PhoneLibraryModel()
        _model = State(initialValue: model)
        // Connected at launch, not when a window appears: iOS starts Cairn in the background to
        // handle a behind alert's Add Session and Push Deadline, and no window shows then (spec-v2 §3).
        NotificationDelegate.shared.configure()
        NotificationDelegate.shared.setAddSessionHandler { await model.addSessionFromBehindAlert(itemID: $0) }
        NotificationDelegate.shared.setPushDeadlineHandler { await model.pushDeadlineFromBehindAlert(itemID: $0) }
        NotificationDelegate.shared.setOpenItemHandler { model.openItem($0) }
    }

    var body: some Scene {
        WindowGroup {
            PhoneShellView(model: model)
                .onChange(of: scenePhase) { _, phase in
                    if phase == .active {
                        model.applicationBecameActive()
                    }
                }
        }
    }
}

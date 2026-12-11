import SwiftUI

@main
struct CairniPhoneApp: App {
    @State private var model = PhoneLibraryModel()
    @Environment(\.scenePhase) private var scenePhase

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

import SwiftUI

@main
struct DualPhoneCompanionApp: App {
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environment(\.layoutDirection, .rightToLeft)
                .environment(\.locale, Locale(identifier: "fa_IR"))
                .preferredColorScheme(.dark)
                .tint(Color(red: 0.18, green: 0.80, blue: 0.56))
        }
        .onChange(of: phase, initial: true) { _, new in
            if new == .active { model.activate() }
            if new == .background { model.enterBackground() }
        }
    }
}

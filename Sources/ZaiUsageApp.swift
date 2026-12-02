import SwiftUI

@main
struct AIUsageApp: App {
    @StateObject private var store = ProviderStore()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(store: store)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

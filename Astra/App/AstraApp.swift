import SwiftUI

@main
struct AstraApp: App {
    @StateObject private var model = AppModel.live()

    var body: some Scene {
        MenuBarExtra("Astra", systemImage: "bolt.fill") {
            MenuBarContentView(model: model)
        }
        .menuBarExtraStyle(.window)
    }
}

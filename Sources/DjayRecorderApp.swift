import SwiftUI

@main
struct DjayRecorderApp: App {
    @StateObject private var controller = RecorderController()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(controller)
        }
        .windowResizability(.contentSize)
    }
}

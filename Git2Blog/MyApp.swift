import SwiftUI

@main
struct Git2BlogApp: App {
    @State private var controller = AppController()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(controller)
                .tint(.teal)
                #if os(macOS)
                .frame(minWidth: 520, minHeight: 580)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 760, height: 760)
        #endif
    }
}

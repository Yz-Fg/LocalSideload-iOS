import SwiftUI

@main
struct LocalSideloadPhoneApp: App {
    @StateObject private var pairing = PairService()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(pairing)
                .onAppear { pairing.start() }
        }
    }
}

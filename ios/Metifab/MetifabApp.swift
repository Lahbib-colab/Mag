import SwiftUI

@main
struct MetifabApp: App {
    var body: some Scene {
        WindowGroup {
            WebContainer()
                .ignoresSafeArea()
                .background(Color(red: 0.03, green: 0.03, blue: 0.05))
        }
    }
}

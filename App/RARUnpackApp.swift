import SwiftUI

@main
struct RARUnpackApp: App {
    var body: some Scene {
        WindowGroup("RAR Unpack") {
            ContentView()
                #if os(macOS)
                .frame(minWidth: 440, minHeight: 630)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 500, height: 690)
        #endif
    }
}

import AppKit
import SwiftUI

@main
struct ClipRelayApp: App {
    @StateObject private var relay = Relay()

    var body: some Scene {
        MenuBarExtra {
            Panel().environmentObject(relay)
        } label: {
            Image(nsImage: MenuIcon.image(connected: !relay.devices.isEmpty && !relay.paused))
        }
        .menuBarExtraStyle(.window)
    }
}

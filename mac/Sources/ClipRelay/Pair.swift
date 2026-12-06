import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// The pairing code, in its own window so it can be held up to a phone.
enum PairWindow {
    private static var window: NSWindow?

    static func show(_ relay: Relay) {
        if window == nil {
            let host = NSHostingController(rootView: PairView().environmentObject(relay))
            let window = NSWindow(contentViewController: host)
            window.title = "Pair a device"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.backgroundColor = NSColor(Theme.ground)
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct PairView: View {
    @EnvironmentObject var relay: Relay
    @State private var copied = false
    @ObservedObject private var look = Look.shared

    var body: some View {
        Group {
            if let request = relay.request { RequestView(request: request) } else { codeView }
        }
        .padding(24)
        .frame(width: 360)
        .background(Theme.ground)
        .foregroundStyle(Theme.ink)
        .preferredColorScheme(.dark)
        .id(look.palette)
        .onChange(of: look.palette) { NSApp.windows.first { $0.title == "Pair a device" }?.backgroundColor = NSColor(Theme.ground) }
        .animation(.easeOut(duration: 0.2), value: relay.request?.id)
    }

    private var codeView: some View {
        let link = relay.pairingLink
        return VStack(spacing: 18) {
            HStack(spacing: 10) {
                Logo(size: 30)
                Text("Pair a device").font(.system(size: 22, weight: .bold))
            }
            .padding(.top, 8)

            Image(nsImage: qrCode(link))
                .interpolation(.none)
                .resizable()
                .frame(width: 240, height: 240)
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 16).fill(.white))
                .overlay(alignment: .center) { Logo(size: 44).padding(6).background(RoundedRectangle(cornerRadius: 8).fill(Theme.ground)) }

            VStack(alignment: .leading, spacing: 8) {
                Step(n: 1, text: "Open ClipRelay on your Android device, on the same Wi-Fi.")
                Step(n: 2, text: "Choose this Mac from the list, or scan this code.")
                Step(n: 3, text: "With no camera, check the code it shows, then accept here.")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Text("This code works once: the device that uses it gets a key of its own, and the code changes. Show it only to your own devices.")
                .font(.system(size: 11)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Text(relay.addresses.map { "\($0):\(relay.port)" }.joined(separator: "  ·  "))
                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer()
                PillButton(title: copied ? "Copied" : "Copy link") {
                    NSPasteboard.general.clearContents()
                    // Marked private, so ClipRelay doesn't send its own key to devices already paired.
                    NSPasteboard.general.setString("", forType: .init("org.nspasteboard.ConcealedType"))
                    NSPasteboard.general.setString(link, forType: .string)
                    copied = true
                }
            }
        }
    }
}

/// Someone wants to pair by code. Accept only if the code here matches the one on the device.
private struct RequestView: View {
    @EnvironmentObject var relay: Relay
    let request: Relay.PairRequest

    var body: some View {
        VStack(spacing: 18) {
            HStack(spacing: 10) {
                Logo(size: 30)
                Text("Pair a device").font(.system(size: 22, weight: .bold))
            }
            .padding(.top, 8)
            VStack(spacing: 6) {
                Image(systemName: "smartphone").font(.system(size: 30)).foregroundStyle(Theme.android)
                Text(request.device).font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Text("wants to share your clipboard").font(.system(size: 13)).foregroundStyle(Theme.muted)
            }
            Text(request.code)
                .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                .padding(.vertical, 14).frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 14).fill(Theme.panel))
            Text("Pair only if \(request.device) shows the same code. A different code means something else is answering.")
                .font(.system(size: 12)).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                PillButton(title: "Decline") { relay.declinePairing() }
                PillButton(title: "Pair", primary: true) { relay.acceptPairing() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }
}

private struct Step: View {
    let n: Int
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Text("\(n)").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.ground)
                .frame(width: 22, height: 22).background(Circle().fill(Theme.apple))
            Text(text).font(.system(size: 13))
        }
    }
}

/// High error correction, so the logo over the middle doesn't stop it scanning.
func qrCode(_ text: String) -> NSImage {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    filter.correctionLevel = "H"
    guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)) else { return NSImage() }
    let rep = NSCIImageRep(ciImage: output)
    let image = NSImage(size: rep.size)
    image.addRepresentation(rep)
    return image
}

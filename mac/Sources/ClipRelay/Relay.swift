import AppKit
import Combine
import CryptoKit
import ServiceManagement

/// Everything the menu bar shows, and the glue between the clipboard and connected devices. Main thread only.
final class Relay: ObservableObject {
    struct Device: Identifiable, Equatable {
        let id: UUID
        let name: String
        let since: Date
    }

    /// A device asking to pair by code. Both screens show `code`; the person accepts here if they match.
    struct PairRequest: Identifiable {
        let id = UUID()
        let device: String
        let code: String
        fileprivate let peer: Peer
        fileprivate let secret: Data
    }

    @Published private(set) var devices: [Device] = []
    @Published private(set) var request: PairRequest?
    /// Kept in memory only, and lost when ClipRelay quits.
    @Published private(set) var history: [Clip] = []
    @Published private(set) var listening = false
    @Published private(set) var problem: String?
    @Published var paused = UserDefaults.standard.bool(forKey: "paused") {
        didSet { UserDefaults.standard.set(paused, forKey: "paused") }
    }
    @Published var openAtLogin = SMAppService.mainApp.status == .enabled {
        didSet {
            guard openAtLogin != (SMAppService.mainApp.status == .enabled) else { return }
            do { openAtLogin ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { problem = "Couldn't change Open at login: \(error.localizedDescription)" }
        }
    }

    let port = defaultPort
    let name = Host.current().localizedName ?? "Mac"

    private let vault = Vault()
    private let watcher = PasteboardWatcher()
    private var server: Server?
    private var peers: [UUID: Peer] = [:]
    private var since: [UUID: Date] = [:]
    /// Clip ids seen recently, so the same message is never applied twice.
    private var seen: [String] = []
    private var pinger: Timer?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init() {
        watcher.onCopy = { [weak self] text, remote in self?.copiedHere(text, remote: remote) }
        watcher.start()
        listen()
        // Routers drop idle connections, often after a few minutes. Every 30 seconds is enough, and costs little.
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.broadcast(Wire(t: "ping")) }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        pinger = timer
        // The first time, say hello with the pairing code, since a menu bar app is otherwise easy to miss.
        if !UserDefaults.standard.bool(forKey: "welcomed") {
            UserDefaults.standard.set(true, forKey: "welcomed")
            DispatchQueue.main.async { PairWindow.show(self) }
        }
    }

    // MARK: Pairing

    /// What the QR code holds: the key, and where to find this Mac.
    var pairingLink: String {
        var parts = URLComponents()
        parts.scheme = "cliprelay"
        parts.host = "pair"
        parts.queryItems = [
            URLQueryItem(name: "v", value: "1"),
            URLQueryItem(name: "k", value: vault.keyText),
            URLQueryItem(name: "n", value: name),
            URLQueryItem(name: "p", value: String(port)),
            URLQueryItem(name: "a", value: localAddresses().joined(separator: ",")),
        ]
        return parts.string ?? ""
    }

    var addresses: [String] { localAddresses() }

    /// A new key. Devices paired before are disconnected, and have to scan the new code.
    func resetPairing() {
        vault.reset()
        peers.values.forEach { $0.close() }
        objectWillChange.send()
    }

    // MARK: Clipboard

    private func copiedHere(_ text: String, remote: Bool) {
        guard !paused else { return }
        let device = remote ? "iPhone or iPad" : name
        add(Clip(text: text, device: device, fromApple: true))
        broadcast(Wire(t: "clip", id: UUID().uuidString, name: device, text: text))
    }

    /// Picked from the history: back on every clipboard.
    func use(_ clip: Clip) {
        watcher.write(clip.text)
        add(Clip(text: clip.text, device: clip.device, fromApple: clip.fromApple))
        broadcast(Wire(t: "clip", id: UUID().uuidString, name: clip.device, text: clip.text))
    }

    func clearHistory() { history.removeAll() }

    private func add(_ clip: Clip) {
        history.removeAll { $0.text == clip.text }
        history.insert(clip, at: 0)
        if history.count > 30 { history.removeLast(history.count - 30) }
    }

    // MARK: Pairing by code

    /// A device without a camera asks to pair. See Pairer in the Android app for the other half.
    private func pairingFrame(_ data: Data, from peer: Peer) {
        guard !peer.verified, !peer.pairing, let wire = try? decoder.decode(Wire.self, from: data), wire.fresh,
              wire.t == "pair-hello", let theirText = wire.pub, let theirs = Data(base64Encoded: theirText),
              let theirKey = try? P256.KeyAgreement.PublicKey(derRepresentation: theirs) else {
            peer.close()
            return
        }
        // One at a time, so nobody can bury a real request under fake ones.
        guard request == nil else {
            sendPlain(Wire(t: "pair-no"), to: peer)
            peer.close()
            return
        }
        let mine = P256.KeyAgreement.PrivateKey()
        guard let shared = try? mine.sharedSecretFromKeyAgreement(with: theirKey) else { peer.close(); return }
        let secret = shared.withUnsafeBytes { Data($0) }
        let ours = mine.publicKey.derRepresentation
        peer.pairing = true
        sendPlain(Wire(t: "pair-offer", name: name, pub: ours.base64EncodedString()), to: peer)
        let request = PairRequest(device: String((wire.name ?? "Android device").prefix(60)), code: pairCode(secret, mac: ours, device: theirs), peer: peer, secret: secret)
        self.request = request
        PairWindow.show(self)
        DispatchQueue.main.asyncAfter(deadline: .now() + 300) { [weak self] in
            if self?.request?.id == request.id { self?.declinePairing() }
        }
    }

    func acceptPairing() {
        guard let request else { return }
        self.request = nil
        let key = SymmetricKey(data: SHA256.hash(data: Data("cliprelay-pair-key".utf8) + request.secret))
        guard let box = try? AES.GCM.seal(vault.keyData, using: key).combined else { request.peer.close(); return }
        sendPlain(Wire(t: "pair-key", box: box.base64EncodedString()), to: request.peer)
        // The device reconnects as itself straight away.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { request.peer.close() }
    }

    func declinePairing() {
        guard let request else { return }
        self.request = nil
        sendPlain(Wire(t: "pair-no"), to: request.peer)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { request.peer.close() }
    }

    private func sendPlain(_ wire: Wire, to peer: Peer) {
        guard let data = try? encoder.encode(wire) else { return }
        peer.send(data, plain: true)
    }

    // MARK: Network

    private func listen() {
        let server = Server(port: port, name: name)
        server.onConnection = { [weak self] peer in DispatchQueue.main.async { self?.adopt(peer) } }
        server.onState = { [weak self] ok, message in
            DispatchQueue.main.async { self?.listening = ok; self?.problem = message }
        }
        do {
            try server.start()
            self.server = server
        } catch {
            problem = "Couldn't listen on port \(port): \(error.localizedDescription)"
        }
    }

    private func adopt(_ peer: Peer) {
        peer.onFrame = { [weak self] peer, data, plain in
            DispatchQueue.main.async { plain ? self?.pairingFrame(data, from: peer) : self?.received(data, from: peer) }
        }
        peer.onClose = { [weak self] peer in DispatchQueue.main.async { self?.drop(peer) } }
        peers[peer.id] = peer
        peer.start()
        // Something that connects without proving it has the key doesn't get to stay.
        // Pairing by code waits for the person, so it gets five minutes instead.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak peer] in
            if let peer, !peer.verified, !peer.pairing { peer.close() }
        }
    }

    private func drop(_ peer: Peer) {
        if request?.peer === peer { request = nil }
        peers[peer.id] = nil
        since[peer.id] = nil
        refreshDevices()
    }

    private func received(_ data: Data, from peer: Peer) {
        // Anything that doesn't open with our key, or is stale, ends the connection.
        guard let plain = vault.open(data), let wire = try? decoder.decode(Wire.self, from: plain), wire.fresh else {
            peer.close()
            return
        }
        switch wire.t {
        case "hello":
            peer.verified = true
            peer.name = String((wire.name ?? "Android").prefix(60))
            since[peer.id] = since[peer.id] ?? Date()
            send(Wire(t: "hello", name: name, nonce: wire.nonce), to: peer)
            refreshDevices()
        case "clip":
            guard peer.verified, !paused, let text = wire.text, !text.isEmpty, let id = wire.id, !seen.contains(id) else { return }
            seen.append(id)
            if seen.count > 200 { seen.removeFirst(100) }
            watcher.write(text)
            add(Clip(text: text, device: peer.name, fromApple: false))
            // On to any other Android devices.
            for other in peers.values where other !== peer && other.verified { send(wire, to: other) }
        default:
            break
        }
    }

    private func send(_ wire: Wire, to peer: Peer) {
        guard let plain = try? encoder.encode(wire), let sealed = vault.seal(plain) else { return }
        peer.send(sealed)
    }

    private func broadcast(_ wire: Wire) {
        for peer in peers.values where peer.verified { send(wire, to: peer) }
    }

    private func refreshDevices() {
        devices = peers.values.filter(\.verified)
            .map { Device(id: $0.id, name: $0.name, since: since[$0.id] ?? Date()) }
            .sorted { $0.since < $1.since }
    }
}

/// Six digits from the shared secret and both public keys. The Android app works them out the same way.
func pairCode(_ secret: Data, mac: Data, device: Data) -> String {
    let hash = Array(SHA256.hash(data: Data("cliprelay-pair-code".utf8) + secret + mac + device))
    let n = (UInt32(hash[0]) << 24 | UInt32(hash[1]) << 16 | UInt32(hash[2]) << 8 | UInt32(hash[3])) % 1_000_000
    let digits = String(format: "%06d", n)
    return "\(digits.prefix(3)) \(digits.suffix(3))"
}

/// This Mac's IPv4 addresses on Wi-Fi and Ethernet, for devices that can't find it through Bonjour.
func localAddresses() -> [String] {
    var result: [String] = []
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0, let first = list else { return [] }
    defer { freeifaddrs(list) }
    for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
        let entry = pointer.pointee
        guard let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
              entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
        let interface = String(cString: entry.ifa_name)
        guard interface.hasPrefix("en") || interface.hasPrefix("bridge") else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
            result.append(String(cString: host))
        }
    }
    return result
}

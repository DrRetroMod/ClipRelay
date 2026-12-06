import AppKit
import Combine
import CryptoKit
import ServiceManagement

/// Everything the menu bar shows, and the glue between the clipboard and connected devices. Main thread only.
final class Relay: ObservableObject {
    /// A paired device, whether connected right now or not.
    struct Device: Identifiable, Equatable {
        let id: UUID
        let name: String
        let connected: Bool
        var overBluetooth = false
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
    var anyConnected: Bool { devices.contains(where: \.connected) }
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

    private let keys = Keyring()
    private let watcher = PasteboardWatcher()
    private var server: Server?
    private var bluetooth: BluetoothServer?
    private var bluetoothProblem: String?
    private var peers: [UUID: Peer] = [:]
    /// Clip ids seen recently, so the same message is never applied twice.
    private var seen: [String] = []
    private var pinger: Timer?
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init() {
        watcher.onCopy = { [weak self] text, remote in self?.copiedHere(text, remote: remote) }
        watcher.start()
        listen()
        if useBluetooth { startBluetooth() }
        // Routers drop idle connections, often after a few minutes. Every 30 seconds is enough, and costs little.
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.broadcast(Wire(t: "ping")) }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        pinger = timer
        refreshDevices()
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
            URLQueryItem(name: "k", value: keys.pendingText),
            URLQueryItem(name: "n", value: name),
            URLQueryItem(name: "p", value: String(port)),
            URLQueryItem(name: "a", value: localAddresses().joined(separator: ",")),
        ]
        return parts.string ?? ""
    }

    var addresses: [String] { localAddresses() }

    /// Forgets every device. Each one is told, and goes back to its pairing screen.
    func resetPairing() {
        for peer in peers.values where peer.verified { send(Wire(t: "unpair"), to: peer) }
        let all = Array(peers.values)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { all.forEach { $0.close() } }
        keys.reset()
        refreshDevices()
    }

    /// Forgets one device. If it's connected, it's told, and goes back to its pairing screen.
    func unpair(_ id: UUID) {
        let connected = peers.values.filter { $0.deviceID == id }
        connected.forEach { send(Wire(t: "unpair"), to: $0) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { connected.forEach { $0.close() } }
        keys.remove(id)
        refreshDevices()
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
        let device = keys.add(name: request.device)
        refreshDevices()
        guard let box = try? AES.GCM.seal(device.key, using: key).combined else { request.peer.close(); return }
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

    /// Lets devices reach this Mac over Bluetooth when they can't over Wi-Fi.
    @Published var useBluetooth = UserDefaults.standard.object(forKey: "bluetooth") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(useBluetooth, forKey: "bluetooth")
            if useBluetooth { startBluetooth() } else { bluetooth?.stop(); bluetooth = nil; bluetoothProblem = nil }
        }
    }

    private func startBluetooth() {
        guard bluetooth == nil else { return }
        let bluetooth = BluetoothServer(name: name)
        bluetooth.onConnection = { [weak self] peer in DispatchQueue.main.async { self?.adopt(peer) } }
        bluetooth.onState = { [weak self] message in DispatchQueue.main.async { self?.bluetoothProblem = message; self?.objectWillChange.send() } }
        bluetooth.start()
        self.bluetooth = bluetooth
    }

    /// Shown in the panel, under any network problem.
    var bluetoothNote: String? { useBluetooth ? bluetoothProblem : nil }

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
        refreshDevices()
    }

    private func received(_ data: Data, from peer: Peer) {
        // The first message shows which device this is, by which key opens it. After that, only that key will do.
        // Anything that doesn't open, or is stale, ends the connection.
        var plain: Data?
        if let key = peer.key {
            plain = keys.open(data, with: key)
        } else if let found = keys.identify(data) {
            peer.key = found.key
            peer.deviceID = found.device?.id
            plain = found.plain
        }
        guard let plain, let wire = try? decoder.decode(Wire.self, from: plain), wire.fresh else {
            peer.close()
            return
        }
        switch wire.t {
        case "hello":
            let deviceName = String((wire.name ?? "Android").prefix(60))
            send(Wire(t: "hello", name: name, nonce: wire.nonce), to: peer)
            guard let id = peer.deviceID else {
                // It used the QR code's key: it becomes a paired device with a key of its own, and reconnects
                // with that. The QR code changes, so the old one can't be used again.
                let device = keys.add(name: deviceName)
                keys.replacePending()
                send(Wire(t: "rekey", box: Keyring.text(device.key)), to: peer)
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { peer.close() }
                refreshDevices()
                objectWillChange.send()
                return
            }
            peer.verified = true
            peer.name = deviceName
            keys.rename(id, to: deviceName)
            refreshDevices()
        case "clip":
            guard peer.verified, !paused, let text = wire.text, !text.isEmpty, let id = wire.id, !seen.contains(id) else { return }
            seen.append(id)
            if seen.count > 200 { seen.removeFirst(100) }
            watcher.write(text)
            add(Clip(text: text, device: peer.name, fromApple: false))
            // On to any other Android devices.
            for other in reachable() where other.deviceID != peer.deviceID { send(wire, to: other) }
        default:
            break
        }
    }

    private func send(_ wire: Wire, to peer: Peer) {
        guard let key = peer.key, let plain = try? encoder.encode(wire), let sealed = keys.seal(plain, with: key) else { return }
        peer.send(sealed)
    }

    private func broadcast(_ wire: Wire) {
        for peer in reachable() { send(wire, to: peer) }
    }

    /// One connection for each device: Wi-Fi when it has it, Bluetooth when that's all there is.
    private func reachable() -> [Peer] {
        var best: [UUID: Peer] = [:]
        var loose: [Peer] = []
        for peer in peers.values where peer.verified {
            guard let id = peer.deviceID else { loose.append(peer); continue }
            if let current = best[id], !current.overBluetooth { continue }
            best[id] = peer
        }
        return Array(best.values) + loose
    }

    private func refreshDevices() {
        let live = peers.values.filter(\.verified)
        let connected = Set(live.compactMap(\.deviceID))
        // Over Bluetooth only if it has no Wi-Fi connection as well.
        let wifi = Set(live.filter { !$0.overBluetooth }.compactMap(\.deviceID))
        devices = keys.devices.map {
            Device(id: $0.id, name: $0.name, connected: connected.contains($0.id), overBluetooth: connected.contains($0.id) && !wifi.contains($0.id))
        }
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

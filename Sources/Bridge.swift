import Foundation
import Network
import Security

struct PlayerReport: Decodable {
    let tab, closed: Int?
    let videoID, title, artist, artistID, albumID, albumTitle, artwork: String?
    let playing, canToggle, canNext, canPrevious, canSeek, canVolume, canRadio, muted, liked, shuffle: Bool?
    let startedAt, position, duration, volume: Double?
    let repeatMode: String?
    let queue: [QueueEntry]?
    let lyrics: [LyricLine]?
    let catalogReply: String?
}

final class Pairing {
    private let key: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "local.musicdesktop.miniplayer.bridge",
        kSecAttrAccount as String: "edge"
    ]
    /// The unpacked build, pinned by "key" in the manifest. A store listing gets its own ID.
    static let extensionOrigins: Set<String> = ["chrome-extension://bopemmbagofagkcmngobmnnlhikjkcad"]
    private(set) var token: String?
    private(set) var blocked = false
    private var requested = Date.distantPast
    private var approvedUntil = Date.distantPast
    private let persistent: Bool

    init(persistent: Bool = true) {
        self.persistent = persistent
        guard persistent else { return }
        var query = key
        query[kSecReturnData as String] = true
        var value: CFTypeRef?
        if SecItemCopyMatching(query as CFDictionary, &value) == errSecSuccess, let data = value as? Data {
            token = String(data: data, encoding: .utf8)
        }
    }

    /// The extension asks at least every 30 seconds while it has no valid secret.
    func isPending(now: Date = Date()) -> Bool { now.timeIntervalSince(requested) < 45 }

    func approve(now: Date = Date()) {
        guard isPending(now: now) else { return }
        approvedUntil = now.addingTimeInterval(90)
        requested = .distantPast
    }

    func decline() {
        blocked = true
        requested = .distantPast
        approvedUntil = .distantPast
    }

    func allowRequests() { blocked = false }

    /// Returns the secret only after the user approved. Otherwise records that someone is waiting.
    func connect(now: Date = Date()) -> String? {
        guard !blocked else { return nil }
        guard now < approvedUntil else {
            requested = now
            return nil
        }
        // Reuse an existing secret so a second Edge profile does not disconnect the first.
        let secret = token ?? (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        if persistent && token == nil {
            let attributes = [kSecValueData as String: Data(secret.utf8)]
            let result = SecItemUpdate(key as CFDictionary, attributes as CFDictionary)
            if result == errSecItemNotFound {
                var item = key.merging(attributes) { _, value in value }
                item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { return nil }
            } else if result != errSecSuccess { return nil }
        }
        approvedUntil = .distantPast
        token = secret
        return secret
    }

    func revoke() -> Bool {
        if persistent {
            let result = SecItemDelete(key as CFDictionary)
            guard result == errSecSuccess || result == errSecItemNotFound else { return false }
        }
        token = nil
        decline()
        return true
    }
}

@MainActor
final class Bridge {
    let pairing: Pairing
    private var listener: NWListener?
    private weak var player: Player?
    private let boundary = Data("\r\n\r\n".utf8)
    private let maxBody = 512 * 1024
    var onConnectionRequest: (() -> Void)?
    private var waiting: [NWConnection] = []
    private var missedWake: String?
    private var timeouts: [ObjectIdentifier: DispatchWorkItem] = [:]

    init(pairing: Pairing = Pairing()) { self.pairing = pairing }

    func start(player: Player) throws {
        self.player = player
        listener?.cancel()
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: 43827)
        let listener = try NWListener(using: parameters)
        self.listener = listener
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            MainActor.assumeIsolated {
                guard let self, self.listener === listener else { return }
                switch state {
                case .failed: player.problem = "Local connection unavailable."
                case .ready: player.problem = nil
                default: break
                }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            connection.stateUpdateHandler = { [weak self, weak connection] state in
                guard case .cancelled = state, let connection else { return }
                MainActor.assumeIsolated { _ = self?.timeouts.removeValue(forKey: ObjectIdentifier(connection)) }
            }
            let timeout = DispatchWorkItem { connection.cancel() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: timeout)
            MainActor.assumeIsolated {
                self?.timeouts[ObjectIdentifier(connection)] = timeout
                self?.receive(connection, buffer: Data())
            }
        }
        listener.start(queue: .main)
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self, let player = self.player, error == nil else { connection.cancel(); return }
                var combined = buffer
                combined.append(data ?? Data())
                guard combined.count <= self.maxBody + 16384 else { connection.cancel(); return }
                if let end = combined.range(of: self.boundary) {
                    guard end.lowerBound <= 16384,
                          let header = String(data: combined[..<end.lowerBound], encoding: .utf8),
                          let length = header.components(separatedBy: "\r\n").first(where: {
                              $0.lowercased().hasPrefix("content-length:")
                          }).flatMap({ Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) }),
                          (0...self.maxBody).contains(length) else { connection.cancel(); return }
                    if combined.count >= end.upperBound + length {
                        let result = self.handle(header, body: combined.subdata(in: end.upperBound..<(end.upperBound + length)), player: player)
                        self.timeouts.removeValue(forKey: ObjectIdentifier(connection))?.cancel()
                        if result.status == Self.hold { self.park(connection, seconds: Double(result.body) ?? 20) }
                        else { self.reply(connection, status: result.status, body: result.body) }
                        return
                    }
                }
                if done { connection.cancel() }
                else { self.receive(connection, buffer: combined) }
            }
        }
    }

    private static let hold = "wait"

    private func reply(_ connection: NWConnection, status: String, body: String) {
        let bytes = Data(body.utf8)
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(response.utf8) + bytes, completion: .contentProcessed { _ in connection.cancel() })
    }

    private func park(_ connection: NWConnection, seconds: Double) {
        waiting.append(connection)
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let index = self.waiting.firstIndex(where: { $0 === connection }) else { return }
                self.waiting.remove(at: index)
                self.reply(connection, status: "200 OK", body: "")
            }
        }
    }

    /// Tells the extension that a tab has a command to collect.
    func wake(tab: String) {
        let parked = waiting
        waiting = []
        // Keep it for the next request when none is parked.
        missedWake = parked.isEmpty ? tab : nil
        for connection in parked { reply(connection, status: "200 OK", body: tab) }
    }

    func handle(_ header: String, body: Data, player: Player) -> (status: String, body: String) {
        let lines = header.components(separatedBy: "\r\n")
        let request = lines[0].split(separator: " ")
        guard request.count == 3, request[0] == "POST" else { return ("404 Not Found", "") }
        func field(_ name: String) -> String? {
            lines.dropFirst().first(where: { $0.lowercased().hasPrefix(name + ":") })
                .map { $0.dropFirst(name.count + 1).trimmingCharacters(in: .whitespaces) }
        }
        guard field("host") == "127.0.0.1:43827",
              field("origin")?.hasPrefix("chrome-extension://") != false else { return ("403 Forbidden", "") }
        if request[1] == "/connect" {
            guard Pairing.extensionOrigins.contains(field("origin") ?? "") else { return ("403 Forbidden", "") }
            let waiting = pairing.isPending()
            let secret = pairing.connect()
            player.setup.refresh()
            if let secret { return ("200 OK", secret) }
            if pairing.blocked { return ("403 Forbidden", "") }
            if !waiting { onConnectionRequest?() }
            return ("202 Accepted", "")
        }
        guard let token = pairing.token, field("x-music-bridge") == token else { return ("403 Forbidden", "") }
        if request[1] == "/wait" {
            if let tab = missedWake {
                missedWake = nil
                return ("200 OK", tab)
            }
            // A current extension asks its tabs to report after each short wait.
            // Older ones stop listening on an empty reply, so hold theirs longer.
            return (Self.hold, field("x-bridge-wait") == "short" ? "3" : "20")
        }
        guard request[1] == "/state", field("x-bridge-version") == "1" else {
            player.problem = "Update the Edge extension."
            return ("409 Conflict", "")
        }
        guard let report = try? JSONDecoder().decode(PlayerReport.self, from: body) else { return ("400 Bad Request", "") }
        if player.problem == "Update the Edge extension." { player.problem = nil }
        return ("200 OK", player.report(report))
    }
}

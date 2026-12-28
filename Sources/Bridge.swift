import Foundation
import Network
import Security

struct PlayerReport: Decodable {
    let tab: Int?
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
    private(set) var token: String?
    private(set) var code: String?
    private var expiry = Date.distantPast
    private var attempts = 0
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

    func begin() {
        code = String(Int.random(in: 10000000...99999999))
        expiry = Date().addingTimeInterval(180)
        attempts = 5
    }

    func pair(_ entry: String, now: Date = Date()) -> String? {
        guard let code, now < expiry, attempts > 0 else { return nil }
        attempts -= 1
        guard code == entry else { return nil }
        let secret = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        if persistent {
            let attributes = [kSecValueData as String: Data(secret.utf8)]
            let result = SecItemUpdate(key as CFDictionary, attributes as CFDictionary)
            if result == errSecItemNotFound {
                var item = key.merging(attributes) { _, value in value }
                item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
                guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { return nil }
            } else if result != errSecSuccess { return nil }
        }
        self.code = nil
        token = secret
        return secret
    }

    func revoke() -> Bool {
        if persistent {
            let result = SecItemDelete(key as CFDictionary)
            guard result == errSecSuccess || result == errSecItemNotFound else { return false }
        }
        token = nil
        code = nil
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { connection.cancel() }
            MainActor.assumeIsolated { self?.receive(connection, buffer: Data()) }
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
                        let bytes = Data(result.body.utf8)
                        let response = "HTTP/1.1 \(result.status)\r\nContent-Type: text/plain; charset=utf-8\r\nCache-Control: no-store\r\nContent-Length: \(bytes.count)\r\nConnection: close\r\n\r\n"
                        connection.send(content: Data(response.utf8) + bytes, completion: .contentProcessed { _ in connection.cancel() })
                        return
                    }
                }
                if done { connection.cancel() }
                else { self.receive(connection, buffer: combined) }
            }
        }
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
        if request[1] == "/pair" {
            guard let entry = field("x-pair-code"), let token = pairing.pair(entry) else { return ("403 Forbidden", "") }
            player.setup.refresh()
            return ("200 OK", token)
        }
        guard let token = pairing.token, field("x-music-bridge") == token else { return ("403 Forbidden", "") }
        guard request[1] == "/state", field("x-bridge-version") == "1" else {
            player.problem = "Update the Edge extension."
            return ("409 Conflict", "")
        }
        guard let report = try? JSONDecoder().decode(PlayerReport.self, from: body) else { return ("400 Bad Request", "") }
        if player.problem == "Update the Edge extension." { player.problem = nil }
        return ("200 OK", player.report(report))
    }
}

import Foundation
import Security

struct Release: Decodable {
    struct Asset: Decodable {
        let name: String
        let browser_download_url: URL
    }
    let tag_name: String
    let assets: [Asset]
    var version: String { tag_name.hasPrefix("v") ? String(tag_name.dropFirst()) : tag_name }
    enum Failure: Error { case unavailable, invalidSignature }
    private static let repo = "pedrovmjm/miniplayer-youtube-music"

    func isNewer(than installed: String) -> Bool {
        version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+$"#, options: .regularExpression) != nil
            && version.compare(installed, options: .numeric) == .orderedDescending
    }

    static func latest() async throws -> Release {
        let url = URL(string: "https://api.github.com/repos/" + repo + "/releases/latest")!
        let (data, response) = try await URLSession.shared.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.unavailable }
        return try JSONDecoder().decode(Release.self, from: data)
    }

    func download(session: URLSession = .shared, to folder: URL? = nil) async throws -> URL {
        #if arch(arm64)
        let name = "Miniplayer-arm64.zip"
        #else
        let name = "Miniplayer-x86_64.zip"
        #endif
        guard let asset = assets.first(where: { $0.name == name }),
              asset.browser_download_url.absoluteString == "https://github.com/" + Self.repo + "/releases/download/" + tag_name + "/" + name,
              let directory = folder ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else {
            throw Failure.unavailable
        }
        let (zip, response) = try await session.download(from: asset.browser_download_url)
        defer { try? FileManager.default.removeItem(at: zip) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Failure.unavailable }
        let stage = directory.appendingPathComponent("Miniplayer-" + UUID().uuidString)
        let archive = Process()
        archive.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        archive.arguments = ["-x", "-k", zip.path, stage.path]
        try archive.run()
        archive.waitUntilExit()
        let app = stage.appendingPathComponent("Miniplayer.app")
        guard archive.terminationStatus == 0, Self.valid(app, version: version) else {
            try? FileManager.default.removeItem(at: stage)
            throw Failure.invalidSignature
        }
        return app
    }

    static func valid(_ url: URL, version: String) -> Bool {
        var own: SecStaticCode?
        var requirement: SecRequirement?
        var candidate: SecStaticCode?
        let flags = SecCSFlags()
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, flags, &own) == errSecSuccess, let own,
              SecCodeCopyDesignatedRequirement(own, flags, &requirement) == errSecSuccess,
              let requirement,
              SecStaticCodeCreateWithPath(url as CFURL, flags, &candidate) == errSecSuccess, let candidate,
              SecStaticCodeCheckValidity(candidate, SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures), requirement) == errSecSuccess,
              let bundle = Bundle(url: url), bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version,
              bundle.object(forInfoDictionaryKey: "BridgeProtocol") as? String == "1" else { return false }
        return true
    }
}

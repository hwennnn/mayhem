import CoreGraphics
import Foundation
import ImageIO

/// Item and champion icons from Data Dragon, cached on disk and in memory. Nothing else is fetched.
public actor IconStore {
    public typealias Loader = @Sendable (URL) async throws -> (Data, URLResponse)

    public static let host = "ddragon.leagueoflegends.com"
    public static let maxBytes = 1_000_000

    public nonisolated let version: String
    private let cacheDirectory: URL
    private let loader: Loader
    private var memory: [URL: CGImage] = [:]
    private var loading: [URL: Task<CGImage?, Never>] = [:]

    public init(version: String, cacheDirectory: URL, loader: Loader? = nil) {
        self.version = version
        self.cacheDirectory = cacheDirectory
        self.loader = loader ?? Self.networkLoader
    }

    public nonisolated func itemURL(id: Int) -> URL? {
        url(kind: "item", name: String(id))
    }

    public nonisolated func championURL(id: String) -> URL? {
        url(kind: "champion", name: id)
    }

    public func item(id: Int) async -> CGImage? {
        await image(at: itemURL(id: id))
    }

    public func champion(id: String) async -> CGImage? {
        await image(at: championURL(id: id))
    }

    /// The decoded image if it is already in memory.
    public func cached(_ url: URL?) -> CGImage? {
        url.flatMap { memory[$0] }
    }

    static func decode(_ data: Data) -> CGImage? {
        guard !data.isEmpty, data.count < maxBytes, let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private nonisolated func url(kind: String, name: String) -> URL? {
        let safe = !name.isEmpty && name.count <= 40 && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let versionSafe = !version.isEmpty && version.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") }
        guard safe, versionSafe else { return nil }
        return URL(string: "https://\(Self.host)/cdn/\(version)/img/\(kind)/\(name).png")
    }

    private func image(at url: URL?) async -> CGImage? {
        guard let url else { return nil }
        if let image = memory[url] { return image }
        if let running = loading[url] { return await running.value }

        let file = cacheDirectory.appendingPathComponent(url.pathComponents.suffix(4).joined(separator: "-"))
        let loader = loader
        let task = Task.detached(priority: .utility) { () -> CGImage? in
            if let data = try? Data(contentsOf: file) {
                if let image = Self.decode(data) { return image }
                try? FileManager.default.removeItem(at: file)
            }
            guard let (data, response) = try? await loader(url),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = Self.decode(data)
            else { return nil }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
            return image
        }
        loading[url] = task
        let image = await task.value
        loading[url] = nil
        memory[url] = image
        return image
    }

    private static let networkLoader: Loader = { url in
        try await session.data(from: url)
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 20
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }()
}

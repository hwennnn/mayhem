import Foundation

public enum TierLabel: String, Codable, Sendable, CaseIterable {
    case op = "OP"
    case t1 = "T1"
    case t2 = "T2"
    case t3 = "T3"
    case t4 = "T4"
    case t5 = "T5"
    case unranked = "Unranked"

    /// AramMeta's published rule for turning its adjusted rate into a label. The rate itself is never kept.
    init(rate: Double) {
        switch rate {
        case 0.55...: self = .op
        case 0.52...: self = .t1
        case 0.50...: self = .t2
        case 0.48...: self = .t3
        case 0.46...: self = .t4
        default: self = .t5
        }
    }
}

/// Champion tier labels for champion select, from AramMeta under its data use terms.
/// Only the labels are stored; one successful fetch per patch.
public final class ChampionTiers: @unchecked Sendable {
    public typealias Loader = @Sendable (URL) async throws -> (Data, URLResponse)

    public static let attribution = "Data: AramMeta"
    public static let siteURL = URL(string: "https://arammeta.com/en/?ref=mayhem")!
    public static let source = URL(string: "https://arammeta.com/api/tier-list.json")!
    public static let retryInterval: TimeInterval = 12 * 60 * 60
    public static let timeout: TimeInterval = 5
    public static let minimumChampions = 100
    public static let plausibleRates = 0.3...0.7

    struct Cache: Codable, Equatable {
        let patch: String
        let fetchedAt: Date
        let labels: [String: TierLabel]
    }

    private let ourPatch: String
    private let champions: [String: String]
    private let cacheFile: URL
    private let loader: Loader
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var cache: Cache?
    private var fetching = false

    /// `champions` maps Data Dragon ids to display names.
    public init(
        patch: String, champions: [String: String], cacheFile: URL,
        loader: Loader? = nil, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.ourPatch = patch
        self.champions = champions
        self.cacheFile = cacheFile
        self.loader = loader ?? Self.networkLoader
        self.now = now
        self.cache = (try? Data(contentsOf: cacheFile)).flatMap { try? Self.decoder.decode(Cache.self, from: $0) }
    }

    public convenience init(store: ContentStore, cacheFile: URL) {
        self.init(patch: store.patch, champions: Dictionary(uniqueKeysWithValues: store.champions.map { ($0.id, $0.name) }), cacheFile: cacheFile)
    }

    /// The patch the labels belong to, or nil while every champion is unranked.
    public var patch: String? {
        usable?.patch
    }

    public func label(for championID: String) -> TierLabel {
        usable?.labels[championID] ?? .unranked
    }

    public func championURL(for championID: String) -> URL {
        let slug = championID.lowercased()
        guard let name = champions[championID], NameMatcher.normalise(name) == slug,
              let url = URL(string: "https://arammeta.com/en/champions/\(slug)/?ref=mayhem")
        else { return Self.siteURL }
        return url
    }

    /// Fetches the labels unless this patch already has them or a failed attempt is less than 12 hours old.
    public func refreshIfNeeded() async {
        guard beginFetch() else { return }
        var labels: [String: TierLabel] = [:]
        if let (data, response) = try? await loader(Self.source), (response as? HTTPURLResponse)?.statusCode == 200 {
            labels = Self.labels(in: data, patch: ourPatch, championIDs: Set(champions.keys)) ?? [:]
        }
        let fresh = Cache(patch: ourPatch, fetchedAt: now(), labels: labels)
        endFetch(fresh)
        if let data = try? Self.encoder.encode(fresh) {
            try? FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: cacheFile, options: .atomic)
        }
    }

    static func labels(in payload: Data, patch: String, championIDs: Set<String>) -> [String: TierLabel]? {
        guard let root = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              root["patch_prefix"] as? String == patch,
              let champs = root["champs"] as? [String: Any], champs.count >= minimumChampions
        else { return nil }
        var labels: [String: TierLabel] = [:]
        for entry in champs.values {
            guard let entry = entry as? [String: Any], let alias = entry["alias"] as? String,
                  let rate = (entry["wr"] as? NSNumber)?.doubleValue, plausibleRates.contains(rate)
            else { return nil }
            if championIDs.contains(alias) {
                labels[alias] = TierLabel(rate: rate)
            }
        }
        return labels.count >= minimumChampions ? labels : nil
    }

    private var usable: Cache? {
        lock.lock()
        defer { lock.unlock() }
        guard let cache, cache.patch == ourPatch, !cache.labels.isEmpty else { return nil }
        return cache
    }

    private func endFetch(_ fresh: Cache) {
        lock.lock()
        defer { lock.unlock() }
        cache = fresh
        fetching = false
    }

    private func beginFetch() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if fetching { return false }
        if let cache, cache.patch == ourPatch {
            if !cache.labels.isEmpty { return false }
            if now().timeIntervalSince(cache.fetchedAt) < Self.retryInterval { return false }
        }
        fetching = true
        return true
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }()

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    private static let networkLoader: Loader = { url in
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(from: url)
    }
}

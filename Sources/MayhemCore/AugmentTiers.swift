import Foundation

/// Internal evidence buckets compatible with earlier patch caches. Never displayed on cards.
public enum AugmentGrade: String, Codable, Sendable, CaseIterable, Comparable {
    case s = "S", a = "A", b = "B", c = "C", d = "D"

    /// Larger is better.
    public var rank: Int {
        switch self {
        case .s: return 4
        case .a: return 3
        case .b: return 2
        case .c: return 1
        case .d: return 0
        }
    }

    public static func < (left: AugmentGrade, right: AugmentGrade) -> Bool {
        left.rank < right.rank
    }

    /// From how far an augment's result sits from the champion's own average, pulled toward zero when few
    /// games back it. Only the letter leaves this function: no rate is stored or shown anywhere.
    init(adjustedLift: Double) {
        switch adjustedLift {
        case 0.03...: self = .s
        case 0.012...: self = .a
        case (-0.012)...: self = .b
        case (-0.03)...: self = .c
        default: self = .d
        }
    }
}

/// A letter and where the augment stands among all of this champion's augments (1 is first).
/// Positions remain for cache compatibility. Fit ignores them.
public struct AugmentRating: Codable, Equatable, Sendable {
    public let grade: AugmentGrade
    public let order: Int

    public init(grade: AugmentGrade, order: Int) {
        self.grade = grade
        self.order = order
    }
}

/// A set of items players build together on one champion: the pair it starts from, then what follows, best first.
public struct ItemPath: Codable, Equatable, Sendable {
    public static let shownItems = 4

    public let name: String
    public let core: [String]
    public let options: [String]

    public init(name: String, core: [String], options: [String]) {
        self.name = name
        self.core = core
        self.options = options
    }

    /// The paths as build rows, the one the player has bought most into first, each listing what to buy next.
    public static func next(_ paths: [ItemPath], owned: [String], limit: Int) -> [BuildPath] {
        let have = Set(owned.map(ContentStore.itemKey))
        let counted = paths.enumerated().compactMap { index, path -> (index: Int, owned: Int, build: BuildPath)? in
            var seen = Set<String>()
            let unique = (path.core + path.options).filter { seen.insert(ContentStore.itemKey($0)).inserted }
            let missing = unique.filter { !have.contains(ContentStore.itemKey($0)) }
            guard !missing.isEmpty else { return nil }
            let count = unique.count - missing.count
            let reason = count > 0 ? "You own \(count). Buy next:" : "Common on this champion."
            let items = Array(missing.prefix(shownItems))
            return (index, count, BuildPath(name: path.name, when: reason, items: items, reason: reason))
        }
        return counted.sorted { $0.owned != $1.owned ? $0.owned > $1.owned : $0.index < $1.index }
            .prefix(limit).map(\.build)
    }
}

/// Augment grades for the champion being played, from AramMeta under its data use terms
/// ("champion + augment" statistics, used as an input to a tool, with attribution).
/// A small patch budget covers both the shared list and champion details. Only derived buckets and paths are kept.
public final class AugmentTiers: @unchecked Sendable {
    public typealias Loader = ChampionTiers.Loader

    public static let attribution = ChampionTiers.attribution
    public static let retryInterval: TimeInterval = 30 * 60
    public static let minimumPool = 30
    public static let plausibleRates = 0.2...0.8
    /// Games at which half of an augment's distance from the average is believed.
    public static let shrinkGames = 800.0

    struct NameCache: Codable, Equatable {
        let patch: String
        /// AramMeta's augment number to its normalised English name.
        let names: [String: String]
        /// AramMeta's item number to its English name. Nil in a cache written before item paths existed.
        var items: [String: String]?
        /// A letter for each of our augments across every champion, for cards the champion's own data lacks.
        /// Nil in a cache written before these existed.
        var overall: [String: AugmentRating]?
        /// Provider-wide eligibility rule, when the list supplies one. No per-card counts are cached.
        var minimumGames: Int?
    }

    struct GradeCache: Codable, Equatable {
        let patch: String
        let fetchedAt: Date
        let grades: [String: AugmentRating]
        /// Nil in a cache written before item paths existed; such a cache is fetched again.
        var paths: [ItemPath]?
    }

    private let patch: String
    /// Normalised augment name to every augment id of ours that carries it.
    private let ours: [String: [String]]
    private let directory: URL
    private let loader: Loader
    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var names: NameCache?
    private var cache: [Int: GradeCache] = [:]
    private var fetching = Set<Int>()
    private var validatedAt: Date?
    private struct Budget: Codable {
        let patch: String
        var used: Int
    }

    /// The provider permits a few requests per patch. Count failures too, across launches.
    private func reserveRequest() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let file = directory.appendingPathComponent("fit-requests.json")
        var budget = Budget(patch: patch, used: 0)
        if FileManager.default.fileExists(atPath: file.path) {
            guard let saved: Budget = Self.read(file), saved.used >= 0 else { return false }
            if saved.patch == patch { budget = saved }
        }
        guard budget.used < 4 else { return false }
        budget.used += 1
        return Self.write(budget, to: file)
    }

    public init(
        patch: String, augments: [(id: String, name: String)], directory: URL,
        loader: Loader? = nil, now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.patch = patch
        var ours: [String: [String]] = [:]
        for augment in augments {
            ours[NameMatcher.normalise(augment.name), default: []].append(augment.id)
        }
        self.ours = ours
        self.directory = directory
        self.loader = loader ?? ChampionTiers.networkLoader
        self.now = now
        if let saved: NameCache = Self.read(directory.appendingPathComponent("augment-names.json")), saved.patch == patch, saved.items != nil, saved.overall != nil {
            names = saved
        }
    }

    public convenience init(store: ContentStore, directory: URL) {
        self.init(patch: store.patch, augments: store.augments.map { ($0.id, $0.name) }, directory: directory)
    }

    public static func championSource(key: Int) -> URL {
        URL(string: "https://arammeta.com/api/champions/\(key).json")!
    }

    /// Grades for a champion by our augment ids; empty until they have been fetched for this patch.
    public func grades(championKey key: Int) -> [String: AugmentRating] {
        lock.lock()
        defer { lock.unlock() }
        if cache[key] == nil, let saved: GradeCache = Self.read(file(key)) {
            cache[key] = saved
        }
        guard let entry = cache[key], entry.patch == patch else { return [:] }
        return entry.grades
    }

    /// Letters across every champion, by our augment ids. Empty until the list has been fetched for this patch.
    public func overallGrades() -> [String: AugmentRating] {
        knownNames(nil)?.overall ?? [:]
    }

    /// What players build on a champion; empty until fetched for this patch.
    public func itemPaths(championKey key: Int) -> [ItemPath] {
        _ = grades(championKey: key)
        lock.lock()
        defer { lock.unlock() }
        guard let entry = cache[key], entry.patch == patch else { return [] }
        return entry.paths ?? []
    }

    /// Fetches this champion's grades unless this patch already has them or a failed try is recent.
    public func refresh(championKey key: Int, onOverall: (@Sendable ([String: AugmentRating]) async -> Void)? = nil) async {
        guard begin(key) else { return }
        var grades: [String: AugmentRating] = [:]
        var paths: [ItemPath] = []
        if let names = await augmentNames() {
            if let overall = names.overall { await onOverall?(overall) }
            let url = Self.championSource(key: key)
            if reserveRequest(), let (data, response) = try? await loader(url), response.url == url, data.count <= 4_000_000,
               (response as? HTTPURLResponse)?.statusCode == 200,
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               Self.matches(root, patch: patch, championKey: key) {
                grades = Self.grades(in: data, names: names.names, ours: ours, minimumGames: names.minimumGames) ?? [:]
                paths = Self.paths(in: data, items: names.items ?? [:])
            }
        }
        // An older cache can have letters without paths. A failed upgrade must not erase them,
        // or mark the missing paths as successfully loaded for the rest of the patch.
        let previous = self.grades(championKey: key)
        let preserve = grades.isEmpty && !previous.isEmpty
        let fresh = GradeCache(patch: patch, fetchedAt: now(), grades: preserve ? previous : grades,
                               paths: preserve && paths.isEmpty ? nil : paths)
        end(key, fresh)
        Self.write(fresh, to: file(key))
    }

    // Current detail files omit these fields. Never accept an explicit mismatch.
    private static func matches(_ root: [String: Any], patch: String, championKey: Int) -> Bool {
        if let supplied = root["patch_prefix"], supplied as? String != patch { return false }
        if let supplied = root["championId"] {
            return supplied as? Int == championKey || supplied as? String == String(championKey)
        }
        return true
    }

    private func augmentNames() async -> NameCache? {
        // A cached name map cannot establish the patch of a newly downloaded, unversioned detail.
        if let known = recentNames() { return known }
        guard reserveRequest(), let (data, response) = try? await loader(ChampionTiers.source),
              response.url == ChampionTiers.source, data.count <= 8_000_000,
              (response as? HTTPURLResponse)?.statusCode == 200,
              let augments = Self.names(in: data, patch: patch)
        else { return nil }
        let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        let fetched = NameCache(patch: patch, names: augments, items: Self.itemNames(in: data),
                                overall: Self.overall(in: data, ours: ours), minimumGames: root?["min_games_per_pair"] as? Int)
        _ = knownNames(fetched)
        Self.write(fetched, to: directory.appendingPathComponent("augment-names.json"))
        return fetched
    }

    /// AramMeta's augment numbers and names, only when the list is for our patch.
    static func names(in payload: Data, patch: String) -> [String: String]? {
        guard let root = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              root["patch_prefix"] as? String == patch,
              let augments = root["augs"] as? [String: Any]
        else { return nil }
        var names: [String: String] = [:]
        var seen = Set<String>()
        for (number, entry) in augments {
            guard let name = (entry as? [String: Any])?["name_en"] as? String else { continue }
            let key = NameMatcher.normalise(name)
            guard let id = Int(number), id > 0, String(id) == number, !key.isEmpty else { continue }
            guard seen.insert(key).inserted else { return nil }
            names[number] = key
        }
        return names.count >= minimumPool ? names : nil
    }

    /// Every augment's standing across all champions, from the list's own measure of how far it sits from average.
    static func overall(in payload: Data, ours: [String: [String]]) -> [String: AugmentRating] {
        guard let root = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let augments = root["augs"] as? [String: Any]
        else { return [:] }
        var scored: [(name: String, lift: Double)] = []
        for entry in augments.values {
            guard let entry = entry as? [String: Any], let name = entry["name_en"] as? String,
                  let lift = (entry["lift"] as? NSNumber)?.doubleValue, abs(lift) < 0.3
            else { continue }
            guard let games = entry["g"] as? Int, games > 0 else { continue }
            if let mix = entry["prevMix"] as? NSNumber, mix.doubleValue > 0 { continue }
            let trust = Double(games) / (Double(games) + shrinkGames)
            scored.append((NameMatcher.normalise(name), lift * trust))
        }
        scored.sort { $0.lift != $1.lift ? $0.lift > $1.lift : $0.name < $1.name }
        var grades: [String: AugmentRating] = [:]
        for (index, row) in scored.enumerated() {
            let rating = AugmentRating(grade: AugmentGrade(adjustedLift: row.lift), order: index + 1)
            for id in ours[row.name] ?? [] { grades[id] = rating }
        }
        return grades
    }

    static func itemNames(in payload: Data) -> [String: String] {
        guard let root = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let items = root["itemLut"] as? [String: Any]
        else { return [:] }
        var names: [String: String] = [:]
        for (number, entry) in items {
            if let name = (entry as? [String: Any])?["e"] as? String, !name.isEmpty { names[number] = name }
        }
        return names
    }

    /// The champion's item sets: names only, what follows the starting pair ordered best first, the poor ones dropped.
    static func paths(in payload: Data, items: [String: String]) -> [ItemPath] {
        guard let root = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let groups = (root["itemClusters"] as? [String: Any])?["groups"] as? [[String: Any]]
        else { return [] }
        func name(_ entry: [String: Any]) -> String? {
            (entry["id"] as? NSNumber).flatMap { items[$0.stringValue] }
        }
        return groups.compactMap { group -> ItemPath? in
            guard let title = group["name_en"] as? String, DisplayGuard.violations(in: title).isEmpty,
                  let core = (group["core"] as? [[String: Any]])?.compactMap(name), !core.isEmpty
            else { return nil }
            let options = (group["options"] as? [[String: Any]] ?? [])
                .compactMap { entry -> (name: String, score: Double)? in
                    guard let item = name(entry), let score = (entry["lcb"] as? NSNumber)?.doubleValue, score >= 0 else { return nil }
                    return (item, score)
                }
                .sorted { $0.score > $1.score }
                .map(\.name)
            return ItemPath(name: title, core: core, options: options)
        }
    }

    /// One champion's pool turned into letters. Nil when the payload does not look like a pool.
    static func grades(in payload: Data, names: [String: String], ours: [String: [String]], minimumGames: Int? = nil) -> [String: AugmentRating]? {
        guard let root = try? JSONSerialization.jsonObject(with: payload) as? [String: Any],
              let pool = root["poolAugments"] as? [[String: Any]], pool.count >= minimumPool
        else { return nil }
        var rows: [(number: Int, games: Double, rate: Double)] = []
        var seen = Set<Int>()
        for entry in pool {
            guard let number = entry["id"] as? Int, number > 0, seen.insert(number).inserted,
                  let games = entry["g"] as? Int, games > 0 else { return nil }
            if let minimumGames, games < minimumGames { continue }
            guard let rate = (entry["wr"] as? NSNumber)?.doubleValue, plausibleRates.contains(rate) else { return nil }
            rows.append((number, Double(games), rate))
        }
        guard rows.count >= minimumPool else { return nil }
        // Bound the influence of a single ubiquitous augment on the comparison pool.
        let median = rows.map(\.games).sorted()[rows.count / 2]
        let cap = 4 * median
        let total: Double = rows.reduce(0) { $0 + min(cap, $1.games) }
        let average: Double = rows.reduce(0) { $0 + $1.rate * min(cap, $1.games) } / total
        var scored: [(number: Int, lift: Double)] = rows.map { row in
            let trust: Double = row.games / (row.games + shrinkGames)
            return (row.number, (row.rate - average) * trust)
        }
        scored.sort { $0.lift != $1.lift ? $0.lift > $1.lift : $0.number < $1.number }
        var grades: [String: AugmentRating] = [:]
        for (index, row) in scored.enumerated() {
            guard let name = names[String(row.number)], let ids = ours[name] else { continue }
            let rating = AugmentRating(grade: AugmentGrade(adjustedLift: row.lift), order: index + 1)
            for id in ids { grades[id] = rating }
        }
        return grades.count >= minimumPool ? grades : nil
    }

    private func end(_ key: Int, _ fresh: GradeCache) {
        lock.lock()
        defer { lock.unlock() }
        cache[key] = fresh
        fetching.remove(key)
    }

    private func recentNames() -> NameCache? {
        lock.lock()
        defer { lock.unlock() }
        guard let validatedAt, (0...60).contains(now().timeIntervalSince(validatedAt)) else { return nil }
        return names
    }

    /// Stores the names when given some; returns what is known.
    private func knownNames(_ fetched: NameCache?) -> NameCache? {
        lock.lock()
        defer { lock.unlock() }
        if let fetched {
            names = fetched
            validatedAt = now()
        }
        return names
    }

    private func begin(_ key: Int) -> Bool {
        _ = grades(championKey: key)
        lock.lock()
        defer { lock.unlock() }
        if fetching.contains(key) { return false }
        if let entry = cache[key], entry.patch == patch {
            if !entry.grades.isEmpty, entry.paths != nil { return false }
            if now().timeIntervalSince(entry.fetchedAt) < Self.retryInterval { return false }
        }
        fetching.insert(key)
        return true
    }

    private func file(_ key: Int) -> URL {
        directory.appendingPathComponent("augments-\(key).json")
    }

    private static func read<Value: Decodable>(_ file: URL) -> Value? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: file)).flatMap { try? decoder.decode(Value.self, from: $0) }
    }

    @discardableResult
    private static func write<Value: Encodable>(_ value: Value, to file: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return false }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? data.write(to: file, options: .atomic)) != nil
    }
}

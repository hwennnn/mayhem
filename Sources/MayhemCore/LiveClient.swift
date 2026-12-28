import Foundation

public struct GameSnapshot: Equatable, Sendable {
    public let gameMode: String
    public let gameTime: Double
    public let championName: String
    public let rawChampionName: String
    public let level: Int
    public let items: [String]

    public init(gameMode: String, gameTime: Double, championName: String, rawChampionName: String, level: Int, items: [String]) {
        self.gameMode = gameMode
        self.gameTime = gameTime
        self.championName = championName
        self.rawChampionName = rawChampionName
        self.level = level
        self.items = items
    }
}

public enum GameState: Equatable, Sendable {
    case noGame
    case loading
    case inGame(GameSnapshot)
}

public struct LiveEndpoint: Equatable, Sendable {
    public static let game = LiveEndpoint(url: URL(string: "https://\(LiveClient.host):\(LiveClient.port)\(LiveClient.path)")!)

    public let url: URL

    public init?(baseURL: URL) {
        guard let components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = components.host?.lowercased(), [LiveClient.host, "localhost"].contains(host),
              components.port != nil, components.user == nil, components.password == nil,
              ["", "/"].contains(components.path), components.query == nil, components.fragment == nil,
              let url = URL(string: "\(scheme)://\(host):\(components.port!)\(LiveClient.path)")
        else { return nil }
        self.url = url
    }

    private init(url: URL) {
        self.url = url
    }
}

public struct LiveFetch: Equatable, Sendable {
    public let state: GameState
    public let outcome: APIOutcome
    public let latencyMs: Int
    public let trust: TrustPath?

    public init(state: GameState, outcome: APIOutcome, latencyMs: Int = 0, trust: TrustPath? = nil) {
        self.state = state
        self.outcome = outcome
        self.latencyMs = latencyMs
        self.trust = trust
    }
}

public enum LiveClient {
    static let host = "127.0.0.1"
    static let port = 2999
    static let path = "/liveclientdata/allgamedata"

    public static func parse(_ data: Data) -> GameState {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let active = root["activePlayer"] as? [String: Any],
              let level = active["level"] as? Int
        else { return .loading }

        let names = identifiers(of: active)
        let players = root["allPlayers"] as? [[String: Any]] ?? []
        let player = players.first { !identifiers(of: $0).isDisjoint(with: names) }
        let game = root["gameData"] as? [String: Any]
        let items = player?["items"] as? [[String: Any]] ?? []

        return .inGame(GameSnapshot(
            gameMode: game?["gameMode"] as? String ?? "",
            gameTime: (game?["gameTime"] as? NSNumber)?.doubleValue ?? 0,
            championName: player?["championName"] as? String ?? "",
            rawChampionName: player?["rawChampionName"] as? String ?? "",
            level: level,
            items: items.compactMap { $0["displayName"] as? String }
        ))
    }

    public static func fetch() async -> GameState {
        await fetchDetailed().state
    }

    public static func fetchDetailed(from endpoint: LiveEndpoint = .game) async -> LiveFetch {
        let started = DispatchTime.now().uptimeNanoseconds
        let trust = LoopbackTrust()
        var state = GameState.noGame
        var outcome: APIOutcome
        do {
            let (data, response) = try await session.data(from: endpoint.url, delegate: trust)
            (state, outcome) = interpret(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch {
            outcome = Self.outcome(for: error)
        }
        let latency = Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000)
        let answered = outcome != .refused && outcome != .timeout
        return LiveFetch(state: state, outcome: outcome, latencyMs: latency, trust: answered && endpoint == .game ? trust.path : nil)
    }

    static func interpret(_ data: Data, status: Int) -> (GameState, APIOutcome) {
        guard status == 200 else { return (.loading, .httpError(status)) }
        let state = parse(data)
        return (state, state == .loading ? .malformed : .ok)
    }

    static func outcome(for error: Error) -> APIOutcome {
        switch (error as? URLError)?.code {
        case .cannotConnectToHost?: return .refused
        case .timedOut?: return .timeout
        case let code?: return .transportError(code.rawValue)
        case nil: return .transportError(0)
        }
    }

    private static func identifiers(of player: [String: Any]) -> Set<String> {
        Set(["riotId", "riotIdGameName", "summonerName"].compactMap { player[$0] as? String }.filter { !$0.isEmpty })
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 1.5
        configuration.timeoutIntervalForResource = 1.5
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.connectionProxyDictionary = [:]
        return URLSession(configuration: configuration)
    }()
}

final class LoopbackTrust: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    static let riotRoot: SecCertificate? = {
        guard let url = Bundle.mayhemCore.url(forResource: "riotgames", withExtension: "pem"),
              let pem = try? String(contentsOf: url, encoding: .utf8)
        else { return nil }
        let base64 = pem.split(whereSeparator: \.isNewline).filter { !$0.hasPrefix("-----") }.joined()
        return Data(base64Encoded: base64).flatMap { SecCertificateCreateWithData(nil, $0 as CFData) }
    }()

    private static let lock = NSLock()
    private static var lastPath: TrustPath?

    var path: TrustPath? {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        return Self.lastPath
    }

    static func decide(host: String, port: Int, method: String, chainIsPinned: () -> Bool) -> TrustPath? {
        guard method == NSURLAuthenticationMethodServerTrust, host == LiveClient.host, port == LiveClient.port else { return nil }
        return chainIsPinned() ? .pinned : .loopbackOnly
    }

    static func chain(_ trust: SecTrust, isAnchoredBy anchors: [SecCertificate]) -> Bool {
        guard !anchors.isEmpty,
              SecTrustSetPolicies(trust, SecPolicyCreateBasicX509()) == errSecSuccess,
              SecTrustSetAnchorCertificates(trust, anchors as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, true) == errSecSuccess,
              SecTrustSetNetworkFetchAllowed(trust, false) == errSecSuccess
        else { return false }
        return SecTrustEvaluateWithError(trust, nil)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let space = challenge.protectionSpace
        guard let trust = space.serverTrust,
              let path = Self.decide(host: space.host, port: space.port, method: space.authenticationMethod, chainIsPinned: {
                  Self.chain(trust, isAnchoredBy: [Self.riotRoot].compactMap { $0 })
              })
        else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        Self.lock.lock()
        Self.lastPath = path
        Self.lock.unlock()
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

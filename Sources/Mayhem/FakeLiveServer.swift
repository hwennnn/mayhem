import Foundation
import Network

/// The game the fake server pretends is running.
struct FakeGame: Equatable {
    var champion: String
    var level: Int
    var mode: String
    /// Game clock at `startedAt` (uptime seconds); it runs on from there.
    var hasDeathcap = false
    var bladeWaltz = false
    var baseTime: Double = 0
    var startedAt: TimeInterval = 0

    static let player = "Rehearsal#0000"

    /// The `allgamedata` fields the production parser reads, shaped like the game's own answer.
    static func payload(champion: String, level: Int, mode: String, gameTime: Double, hasDeathcap: Bool = false,
                        bladeWaltz: Bool = false) -> Data {
        let spells = [
            "summonerSpellOne": ["displayName": "Flash", "rawDisplayName": "GeneratedTip_SummonerSpell_SummonerFlash_DisplayName"],
            "summonerSpellTwo": bladeWaltz
                ? ["displayName": "Blade Waltz", "rawDisplayName": "GeneratedTip_SummonerSpell_ARAM_BladeWaltz_DisplayName"]
                : ["displayName": "Heal", "rawDisplayName": "GeneratedTip_SummonerSpell_SummonerHeal_DisplayName"],
        ]
        let root: [String: Any] = [
            "activePlayer": ["level": level, "riotId": player, "summonerName": player],
            "allPlayers": [[
                "riotId": player, "summonerName": player, "championName": champion,
                "summonerSpells": spells,
                "rawChampionName": "game_character_displayname_\(champion.filter(\.isLetter))",
                "level": level, "items": hasDeathcap ? [["itemID": 3089, "displayName": "Rabadon's Deathcap"]] : [[String: Any]](),
            ]],
            "gameData": ["gameMode": mode, "gameTime": gameTime, "mapNumber": 12],
        ]
        return (try? JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])) ?? Data()
    }

    func payload(now: TimeInterval) -> Data {
        Self.payload(champion: champion, level: level, mode: mode, gameTime: baseTime + max(0, now - startedAt), hasDeathcap: hasDeathcap, bladeWaltz: bladeWaltz)
    }
}

enum FakeAnswer: Equatable {
    /// Nothing listens: the connection is refused, like when no game runs.
    case refuse
    /// Accepts the connection and never answers.
    case timeout
    case malformed
    case http(Int)
    case game(FakeGame)

    /// The bytes to send back, or nil when nothing is sent.
    func response(now: TimeInterval) -> Data? {
        switch self {
        case .refuse, .timeout:
            return nil
        case .malformed:
            return Self.http(status: 200, body: Data("{\"activePlayer\": {\"level\": ".utf8))
        case .http(let status):
            return Self.http(status: status, body: Data("{\"errorCode\":\"RESOURCE_NOT_FOUND\",\"httpStatus\":\(status)}".utf8))
        case .game(let game):
            return Self.http(status: 200, body: game.payload(now: now))
        }
    }

    static func http(status: Int, body: Data) -> Data {
        let head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        return Data(head.utf8) + body
    }
}

/// A stand-in for the game's Live Client Data API. It listens on 127.0.0.1 only, on a port the
/// system picks, and answers whatever the rehearsal script last told it to.
final class FakeLiveServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "mayhem.fake-live-client")
    private var listener: NWListener?
    private var answer = FakeAnswer.refuse
    private var open: [NWConnection] = []
    private(set) var port: UInt16 = 0

    var baseURL: URL {
        URL(string: "http://127.0.0.1:\(port)")!
    }

    /// Picks the port. Nothing listens until an answer other than `.refuse` is set.
    func start() throws {
        try listen()
        stopListening()
    }

    func set(_ answer: FakeAnswer) throws {
        let wasRefusing = queue.sync { () -> Bool in
            let was = self.answer == .refuse
            self.answer = answer
            return was
        }
        if answer == .refuse, !wasRefusing {
            stopListening()
        } else if answer != .refuse, wasRefusing {
            try listen()
        }
    }

    func stop() {
        stopListening()
    }

    private func listen() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        let listener = try NWListener(using: parameters)
        let ready = DispatchSemaphore(value: 0)
        var failure: NWError?
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                ready.signal()
            case .failed(let error):
                failure = error
                ready.signal()
            default:
                break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            self?.serve(connection)
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success, failure == nil, let bound = listener.port?.rawValue else {
            listener.cancel()
            throw failure ?? NWError.posix(.ETIMEDOUT)
        }
        queue.sync {
            self.listener = listener
            self.port = bound
        }
    }

    private func stopListening() {
        let done = DispatchSemaphore(value: 0)
        queue.sync {
            for connection in open {
                connection.cancel()
            }
            open = []
            guard let listener else {
                done.signal()
                return
            }
            listener.stateUpdateHandler = { state in
                if case .cancelled = state {
                    done.signal()
                }
            }
            listener.cancel()
            self.listener = nil
        }
        _ = done.wait(timeout: .now() + 2)
    }

    private func serve(_ connection: NWConnection) {
        open.append(connection)
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] request, _, _, _ in
            guard let self else { return }
            guard request != nil, let response = self.answer.response(now: ProcessInfo.processInfo.systemUptime) else {
                // Say nothing; let go of the connection once the client gives up.
                connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { _, _, _, _ in self.drop(connection) }
                return
            }
            connection.send(content: response, completion: .contentProcessed { _ in self.drop(connection) })
        }
    }

    private func drop(_ connection: NWConnection) {
        connection.cancel()
        open.removeAll { $0 === connection }
    }
}

import CoreGraphics
import Foundation

public struct ChampSelectHeading: Equatable, Decodable, Sendable {
    public let text: String
    public let bench: Bool?
}

public struct ReadChampion: Equatable, Sendable {
    public let championID: String
    public let box: CGRect

    public init(championID: String, box: CGRect) {
        self.championID = championID
        self.box = box
    }
}

public struct ChampSelectReading: Equatable, Sendable {
    /// Champion names read as text, top to bottom, then left to right. Which one is the local player's is unknown.
    public let champions: [ReadChampion]
    public let benchVisible: Bool

    public init(champions: [ReadChampion], benchVisible: Bool) {
        self.champions = champions
        self.benchVisible = benchVisible
    }
}

/// Reads champion select from a capture of the client window. Screen text only; the client API is never used.
public enum ChampSelectReader {
    public static let rowTolerance: CGFloat = 0.02

    public static func read(_ image: CGImage, store: ContentStore) async -> ChampSelectReading? {
        let words = store.champions.map(\.name) + store.champSelectHeadings.map(\.text)
        let lines = await CardReader.recognise(image, customWords: words, band: CGRect(x: 0, y: 0, width: 1, height: 1))
        return reading(in: lines, store: store)
    }

    /// The reading with every text line it was made from. Only for the tool that reads a saved picture.
    public static func readWithLines(_ image: CGImage, store: ContentStore) async -> (reading: ChampSelectReading?, lines: [TracedLine]) {
        let words = store.champions.map(\.name) + store.champSelectHeadings.map(\.text)
        let lines = await CardReader.recognise(image, customWords: words, band: CGRect(x: 0, y: 0, width: 1, height: 1))
        let traced = lines.sorted { ($0.box.minY, $0.box.minX) < ($1.box.minY, $1.box.minX) }.map {
            TracedLine(text: $0.text, box: $0.box, confidence: $0.confidence, heading: false)
        }
        return (reading(in: lines, store: store), traced)
    }

    /// Text a heading may be found in: each line, and each pair of lines stacked one right under the other.
    /// The client sets "AVAILABLE CHAMPIONS" on two lines, and the reader returns them separately.
    static func headingTexts(in lines: [TextLine]) -> [String] {
        let usable = lines.filter { $0.confidence >= WexiSlots.minimumConfidence }
        var texts = usable.map { NameMatcher.normalise($0.text) }
        for upper in usable {
            for lower in usable where lower.box.minY > upper.box.minY {
                let height = min(upper.box.height, lower.box.height)
                let gap = lower.box.minY - upper.box.maxY
                let overlap = min(upper.box.maxX, lower.box.maxX) - max(upper.box.minX, lower.box.minX)
                guard gap > -height * 0.3, gap < height * 0.9, overlap > min(upper.box.width, lower.box.width) * 0.5 else { continue }
                texts.append(NameMatcher.normalise(upper.text + lower.text))
            }
        }
        return texts
    }

    static func reading(in lines: [TextLine], store: ContentStore) -> ChampSelectReading? {
        let texts = headingTexts(in: lines)
        let seen = store.champSelectHeadings.filter { heading in
            let key = NameMatcher.normalise(heading.text)
            return texts.contains { $0.contains(key) }
        }
        guard !seen.isEmpty else { return nil }

        var champions: [ReadChampion] = []
        for line in lines.sorted(by: { $0.box.midY < $1.box.midY }) {
            guard line.confidence >= WexiSlots.minimumConfidence, let match = store.championMatcher.strictMatch(line.text),
                  match.isExact || line.confidence >= WexiSlots.fuzzyConfidence,
                  !champions.contains(where: { $0.championID == match.augment.id })
            else { continue }
            champions.append(ReadChampion(championID: match.augment.id, box: line.box))
        }

        var rows: [[ReadChampion]] = []
        for champion in champions {
            if let last = rows.indices.last, abs(rows[last][0].box.midY - champion.box.midY) < rowTolerance {
                rows[last].append(champion)
            } else {
                rows.append([champion])
            }
        }
        return ChampSelectReading(
            champions: rows.flatMap { $0.sorted { $0.box.midX < $1.box.midX } },
            benchVisible: seen.contains { $0.bench == true }
        )
    }
}

/// Follows champion select from screen readings and hands over when the game answers.
public struct LobbyTracker: Equatable, Sendable {
    public static let missesToClear = 2

    public enum Phase: String, Sendable {
        case idle, champSelect, handoff
    }

    public struct Output: Equatable, Sendable {
        public let phase: Phase
        public let championIDs: [String]
        public let benchVisible: Bool
        public let changed: Bool
    }

    private var phase = Phase.idle
    private var championIDs: [String] = []
    private var benchVisible = false
    private var misses = 0

    public init() {}

    public mutating func reading(_ reading: ChampSelectReading?) -> Output {
        let before = self
        if phase != .handoff {
            if let reading {
                phase = .champSelect
                championIDs = reading.champions.map(\.championID)
                benchVisible = reading.benchVisible
                misses = 0
            } else if phase == .champSelect {
                misses += 1
                if misses >= Self.missesToClear {
                    clear(to: .idle)
                }
            }
        }
        return output(since: before)
    }

    /// Call with every Live Client result: once the game answers, champion select is over.
    public mutating func liveClient(_ state: GameState) -> Output {
        let before = self
        if state != .noGame {
            clear(to: .handoff)
        } else if phase == .handoff {
            clear(to: .idle)
        }
        return output(since: before)
    }

    private mutating func clear(to next: Phase) {
        self = LobbyTracker()
        phase = next
    }

    private func output(since before: LobbyTracker) -> Output {
        let changed = before.phase != phase || before.championIDs != championIDs || before.benchVisible != benchVisible
        return Output(phase: phase, championIDs: championIDs, benchVisible: benchVisible, changed: changed)
    }
}

public enum MockLobby {
    public enum Scene: Equatable, Sendable {
        case lobby(team: [String], bench: [String])
        case otherMode(team: [String])
        case countdown(team: [String], bench: [String], seconds: Int)
        case clientPage(names: [String])
    }

    public static func render(_ scene: Scene, size: CGSize, scale: CGFloat = 1, backdrop: MockBackdrop = .stress) -> CGImage {
        MockCanvas.draw(size: size, scale: scale, backdrop: backdrop) { canvas in
            switch scene {
            case let .lobby(team, bench):
                canvas.lobby(team: team, bench: bench)
            case let .otherMode(team):
                canvas.lobby(team: team, bench: nil)
            case let .countdown(team, bench, seconds):
                canvas.lobby(team: team, bench: bench)
                canvas.text(String(seconds), x: 0.4, top: 0.4, width: 0.2, size: 0.12, bold: true, centred: true)
            case let .clientPage(names):
                canvas.clientPage(names)
            }
        }
    }
}

extension MockCanvas {
    private static let players = ["Paper Lantern", "Quiet Harbor", "Tin Whistle", "Moss Garden", "Blue Kettle"]

    func lobby(team: [String], bench: [String]?) {
        text("PICK YOUR CHAMPION", x: 0.3, top: 0.03, width: 0.4, size: 0.034, bold: true, centred: true)
        text("27", x: 0.47, top: 0.08, width: 0.06, size: 0.03, centred: true)
        if let bench {
            panel(x: 0.25, top: 0.14, width: 0.62, height: 0.12)
            text("Available Champions", x: 0.26, top: 0.145, width: 0.3, size: 0.02, gray: 0.75)
            for (index, name) in bench.enumerated() {
                text(name, x: 0.26 + CGFloat(index) * 0.12, top: 0.2, width: 0.115, height: 0.04, size: 0.02)
            }
        }
        for (index, name) in team.enumerated() {
            let top = 0.2 + CGFloat(index) * 0.13
            panel(x: 0.02, top: top, width: 0.2, height: 0.11)
            text(name, x: 0.03, top: top + 0.012, width: 0.18, height: 0.04, size: 0.026, bold: true)
            text(Self.players[index % Self.players.count], x: 0.03, top: top + 0.06, width: 0.18, height: 0.04, size: 0.02, gray: 0.7)
        }
        panel(x: 0.3, top: 0.86, width: 0.4, height: 0.1)
        text("Runes", x: 0.32, top: 0.89, width: 0.1, size: 0.022)
        text("Flash", x: 0.46, top: 0.89, width: 0.08, size: 0.022)
        text("Mark", x: 0.56, top: 0.89, width: 0.08, size: 0.022)
    }

    func clientPage(_ names: [String]) {
        text("Collection", x: 0.04, top: 0.04, width: 0.3, size: 0.034, bold: true)
        for (index, tab) in ["Home", "Play", "Loot", "Store"].enumerated() {
            text(tab, x: 0.5 + CGFloat(index) * 0.1, top: 0.045, width: 0.09, size: 0.024)
        }
        for (index, name) in names.enumerated() {
            text(name, x: 0.05 + CGFloat(index % 5) * 0.18, top: 0.2 + CGFloat(index / 5) * 0.12, width: 0.17, height: 0.04, size: 0.022)
        }
    }
}

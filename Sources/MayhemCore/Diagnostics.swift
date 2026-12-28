import Foundation

public enum PermissionState: String, Sendable {
    case granted, denied, unknown
}

public enum APIOutcome: Equatable, Sendable {
    case ok
    case refused
    case timeout
    case httpError(Int)
    case malformed
    case transportError(Int)
}

public enum TrustPath: String, Sendable {
    case pinned, loopbackOnly
}

public enum GamePhase: String, Sendable {
    case noGame, loading, inGame, picker
}

public enum GameModeKind: String, Sendable {
    case kiwi, aram, cherry, classic, other

    public init(gameMode: String) {
        switch gameMode.uppercased() {
        case "KIWI": self = .kiwi
        case "ARAM": self = .aram
        case "CHERRY": self = .cherry
        case "CLASSIC": self = .classic
        default: self = .other
        }
    }

    public var offersAugments: Bool { self != .classic }
}

public enum ConfidenceBucket: String, Sendable {
    case exact, high, medium, low, none

    public init(similarity: Double?) {
        switch similarity {
        case nil: self = .none
        case let value? where value >= 1: self = .exact
        case let value? where value >= 0.93: self = .high
        case let value? where value >= 0.85: self = .medium
        default: self = .low
        }
    }
}

public enum OverlayReason: String, Sendable {
    case newOffer, offerChanged, cardsGone, newGame, gameEnded
}

public enum DiscardReason: String, Sendable {
    case stale, noGame, modeGated
}

public enum FailureReason: Equatable, Sendable {
    case noWindow
    case captureFailed(Int)
    case permissionMissing
    case contentLoadFailed
}

public struct DiagnosticVersion: Equatable, Sendable {
    public let parts: [Int]

    public init(_ parts: Int...) {
        self.parts = parts
    }

    public init?(_ text: String) {
        let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = pieces.compactMap { $0.count <= 5 && $0.allSatisfy(\.isASCII) ? Int($0) : nil }
        guard (1...4).contains(pieces.count), numbers.count == pieces.count, numbers.allSatisfy({ $0 >= 0 }) else { return nil }
        self.parts = numbers
    }

    public init(_ version: OperatingSystemVersion) {
        self.parts = [version.majorVersion, version.minorVersion, version.patchVersion]
    }

    var text: String { parts.map(String.init).joined(separator: ".") }
}

public enum DiagnosticEvent: Equatable, Sendable {
    case versions(app: DiagnosticVersion?, contentPatch: DiagnosticVersion?, os: DiagnosticVersion)
    case permission(PermissionState)
    case api(outcome: APIOutcome, latencyMs: Int, trust: TrustPath?)
    case phase(from: GamePhase, to: GamePhase)
    case gameMode(GameModeKind)
    case capture(windowWidth: Int, windowHeight: Int, pixelWidth: Int, pixelHeight: Int, scale: Double, onScreen: Bool, frontmost: Bool)
    case ocr(durationMs: Int, lines: Int, slots: Int, lowest: ConfidenceBucket)
    case overlay(shown: Bool, reason: OverlayReason, cards: Int)
    case readingDiscarded(DiscardReason)
    case failure(FailureReason)

    var kind: String {
        switch self {
        case .versions: return "versions"
        case .permission: return "permission"
        case .api: return "api"
        case .phase: return "phase"
        case .gameMode: return "mode"
        case .capture: return "capture"
        case .ocr: return "ocr"
        case .overlay: return "overlay"
        case .readingDiscarded: return "discarded"
        case .failure: return "failure"
        }
    }

    var line: String {
        switch self {
        case let .versions(app, patch, os):
            return "versions app=\(app?.text ?? "unknown") content=\(patch?.text ?? "unknown") os=\(os.text)"
        case let .permission(state):
            return "permission \(state.rawValue)"
        case let .api(outcome, latency, trust):
            return "api \(Self.text(outcome)) \(latency)ms" + (trust.map { " trust=\($0.rawValue)" } ?? "")
        case let .phase(from, to):
            return "phase \(from.rawValue) -> \(to.rawValue)"
        case let .gameMode(mode):
            return "mode \(mode.rawValue)"
        case let .capture(width, height, pixelWidth, pixelHeight, scale, onScreen, frontmost):
            return "capture window=\(width)x\(height)pt pixels=\(pixelWidth)x\(pixelHeight) scale=\(String(format: "%.2f", scale)) onScreen=\(onScreen) frontmost=\(frontmost)"
        case let .ocr(duration, lines, slots, lowest):
            return "ocr \(duration)ms lines=\(lines) slots=\(min(max(slots, 0), 3)) lowest=\(lowest.rawValue)"
        case let .overlay(shown, reason, cards):
            return "overlay \(shown ? "show" : "hide") reason=\(reason.rawValue) cards=\(cards)"
        case let .readingDiscarded(reason):
            return "discarded reading reason=\(reason.rawValue)"
        case let .failure(reason):
            switch reason {
            case .noWindow: return "failure noWindow"
            case let .captureFailed(code): return "failure captureFailed(\(code))"
            case .permissionMissing: return "failure permissionMissing"
            case .contentLoadFailed: return "failure contentLoadFailed"
            }
        }
    }

    private static func text(_ outcome: APIOutcome) -> String {
        switch outcome {
        case .ok: return "ok"
        case .refused: return "refused"
        case .timeout: return "timeout"
        case let .httpError(code): return "httpError(\(code))"
        case .malformed: return "malformed"
        case let .transportError(code): return "transportError(\(code))"
        }
    }
}

public final class DiagnosticsLog: @unchecked Sendable {
    public static let capacity = 400
    public static let perKindPerMinute = 12
    public static let fileLimit = 256 * 1024

    private struct Entry {
        let time: TimeInterval
        let event: DiagnosticEvent
        var count: Int
    }

    private let lock = NSLock()
    private let clock: @Sendable () -> TimeInterval
    private let start: TimeInterval
    private let header: String
    private let file: URL?
    private var fileSize = 0
    private var entries: [Entry] = []
    private var recent: [String: [TimeInterval]] = [:]
    private var dropped: [String: Int] = [:]

    public init(
        file: URL? = nil,
        launchDate: Date = Date(),
        clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        self.header = "Mayhem diagnostics, launched \(formatter.string(from: launchDate))"
        self.clock = clock
        self.start = clock()
        self.file = file
        if let file {
            fileSize = (try? Data(contentsOf: file).count) ?? 0
            append(header)
        }
    }

    public func record(_ event: DiagnosticEvent) {
        record([event])
    }

    public func record(_ events: [DiagnosticEvent]) {
        lock.lock()
        defer { lock.unlock() }
        let time = clock() - start
        for event in events {
            add(event, at: time)
        }
    }

    public func report() -> String {
        lock.lock()
        defer { lock.unlock() }
        var lines = [header, "events kept: \(entries.count) of the last \(Self.capacity)"]
        if !dropped.isEmpty {
            lines.append("rate limited: " + dropped.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
        }
        lines += entries.map(Self.line)
        return lines.joined(separator: "\n") + "\n"
    }

    private func add(_ event: DiagnosticEvent, at time: TimeInterval) {
        if let last = entries.indices.last, entries[last].event == event {
            entries[last].count += 1
            return
        }
        let kind = event.kind
        let window = (recent[kind] ?? []).filter { time - $0 < 60 }
        guard window.count < Self.perKindPerMinute else {
            recent[kind] = window
            dropped[kind, default: 0] += 1
            return
        }
        recent[kind] = window + [time]

        if let last = entries.last, last.count > 1 {
            append("            repeated x\(last.count)")
        }
        let entry = Entry(time: time, event: event, count: 1)
        entries.append(entry)
        if entries.count > Self.capacity {
            entries.removeFirst(entries.count - Self.capacity)
        }
        append(Self.line(entry))
    }

    private static func line(_ entry: Entry) -> String {
        String(format: "+%09.3f ", entry.time) + entry.event.line + (entry.count > 1 ? " x\(entry.count)" : "")
    }

    private func append(_ line: String) {
        guard let file else { return }
        var data = Data((line + "\n").utf8)
        if fileSize + data.count > Self.fileLimit {
            let rotated = file.appendingPathExtension("1")
            try? FileManager.default.removeItem(at: rotated)
            try? FileManager.default.moveItem(at: file, to: rotated)
            fileSize = 0
            if line != header {
                data = Data((header + "\n").utf8) + data
            }
        }
        if fileSize == 0 {
            try? data.write(to: file)
        } else if let handle = try? FileHandle(forWritingTo: file) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.close()
        }
        fileSize += data.count
    }
}

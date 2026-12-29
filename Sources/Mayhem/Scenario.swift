import CoreGraphics
import Foundation
import MayhemCore

/// One line of a rehearsal script.
enum ScenarioStep: Equatable {
    enum API: Equatable {
        case refuse
        case timeout
        case malformed
        case http(Int)
        /// A new game from game time zero.
        case game(champion: String, level: Int, mode: String)
        /// The running game reaches this level.
        case level(Int)
        /// The running game answers again after trouble.
        case resume
    }

    enum Scene: Equatable {
        case picker([String])
        case unreadable(index: Int, names: [String])
        case shop
        case combat
        case scoreboard(sentence: String, stacked: [String])
    }

    /// What the mock League client window shows.
    enum Lobby: Equatable {
        /// Champion select. An empty bench list is a lobby with nobody on the bench.
        case show(team: [String], bench: [String])
        /// Another client page: champion select was cancelled.
        case page([String])
        case front(Bool)
        /// The client window goes away.
        case close
    }

    struct LobbyExpectation: Equatable {
        var shown: Bool
        /// Champion names the panel must list, in any order. Nil skips the comparison.
        var names: [String]?
        var within: TimeInterval = 10
        var hold: TimeInterval = 0
    }

    struct Expectation: Equatable {
        var phase: GamePhase?
        var overlayShown: Bool
        var champion: String?
        /// Seconds the app has to get there.
        var within: TimeInterval = 10
        /// Seconds it then has to stay there.
        var hold: TimeInterval = 0
    }

    case section(String)
    case checkFit
    /// Optional sizes are skipped, with everything up to the next `size`, when the screen is too small.
    case size(CGSize, optional: Bool)
    case move(CGSize)
    case api(API)
    case scene(Scene)
    /// Holds the next reading back this long, so a later one overtakes it.
    case delayReading(TimeInterval)
    case permission(missing: Bool)
    case front(Bool)
    case wait(TimeInterval)
    case expect(Expectation)
    case lobby(Lobby)
    case expectLobby(LobbyExpectation)
}

struct ScenarioError: Error, Equatable, CustomStringConvertible {
    let line: Int
    let message: String

    var description: String { "line \(line): \(message)" }
}

struct Scenario: Equatable {
    struct Line: Equatable {
        let number: Int
        let text: String
        let step: ScenarioStep
    }

    let lines: [Line]

    /// Parses a script. `$name` is replaced from `variables` first; `#` starts a comment.
    static func parse(_ script: String, variables: [String: String] = [:]) throws -> Scenario {
        var lines: [Line] = []
        for (index, raw) in script.components(separatedBy: .newlines).enumerated() {
            let number = index + 1
            let text = try substitute(raw, variables, line: number).trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("#") { continue }
            lines.append(Line(number: number, text: text, step: try step(text, line: number)))
        }
        return Scenario(lines: lines)
    }

    private static func substitute(_ text: String, _ variables: [String: String], line: Int) throws -> String {
        guard text.contains("$") else { return text }
        var result = ""
        var rest = Substring(text)
        while let dollar = rest.firstIndex(of: "$") {
            result += rest[..<dollar]
            let name = rest[rest.index(after: dollar)...].prefix { $0.isLetter || $0.isNumber }
            guard let value = variables[String(name)] else {
                throw ScenarioError(line: line, message: "unknown variable $\(name)")
            }
            result += value
            rest = rest[rest.index(dollar, offsetBy: name.count + 1)...]
        }
        return result + rest
    }

    private static func step(_ text: String, line: Int) throws -> ScenarioStep {
        func fail(_ message: String) -> ScenarioError { ScenarioError(line: line, message: message) }
        let parts = text.split(separator: " ", maxSplits: 1).map(String.init)
        let word = parts[0]
        let rest = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : ""

        func seconds(_ text: String) throws -> TimeInterval {
            guard let value = TimeInterval(text), value >= 0 else { throw fail("expected seconds, got \"\(text)\"") }
            return value
        }
        func pair(_ text: String, _ separator: Character) throws -> CGSize {
            let numbers = text.split(separator: separator).map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard numbers.count == 2, let first = numbers[0], let second = numbers[1] else {
                throw fail("expected two numbers, got \"\(text)\"")
            }
            return CGSize(width: first, height: second)
        }
        func names(_ text: String) throws -> [String] {
            let names = text.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard !names.isEmpty, !names.contains("") else { throw fail("expected names separated by |") }
            return names
        }
        func options(_ text: String) throws -> [String: String] {
            var options: [String: String] = [:]
            for option in text.split(separator: " ") {
                let pieces = option.split(separator: "=", maxSplits: 1).map(String.init)
                guard pieces.count == 2 else { throw fail("expected key=value, got \"\(option)\"") }
                options[pieces[0]] = pieces[1].replacingOccurrences(of: "_", with: " ")
            }
            return options
        }

        switch word {
        case "check-fit": return .checkFit
        case "section":
            return .section(rest)
        case "size", "size?":
            let size = try pair(rest, "x")
            guard size.width >= 320, size.height >= 240 else { throw fail("size is too small") }
            return .size(size, optional: word == "size?")
        case "move":
            return .move(try pair(rest, ","))
        case "wait":
            return .wait(try seconds(rest))
        case "lobby":
            let pieces = rest.split(separator: " ", maxSplits: 1).map(String.init)
            let argument: String = pieces.count == 2 ? pieces[1] : ""
            func champions(_ text: String) -> [String] {
                text.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "_", with: " ") }.filter { !$0.isEmpty }
            }
            switch pieces.first ?? "" {
            case "show":
                let halves = argument.split(separator: ";", omittingEmptySubsequences: false).map(String.init)
                guard halves.count == 2, !champions(halves[0]).isEmpty else { throw fail("lobby show needs: team | names ; bench | names") }
                return .lobby(.show(team: champions(halves[0]), bench: champions(halves[1])))
            case "page":
                return .lobby(.page(champions(argument)))
            case "front":
                guard ["yes", "no"].contains(argument) else { throw fail("lobby front is yes or no") }
                return .lobby(.front(argument == "yes"))
            case "close":
                return .lobby(.close)
            default:
                throw fail("unknown lobby step \"\(rest)\"")
            }
        case "expect-lobby":
            let pieces = rest.split(separator: " ", maxSplits: 1).map(String.init)
            guard let state = pieces.first, ["shown", "hidden"].contains(state) else { throw fail("expect-lobby needs shown or hidden") }
            var expectation = ScenarioStep.LobbyExpectation(shown: state == "shown")
            let options = try options(pieces.count == 2 ? pieces[1] : "")
            if let names = options["names"] {
                expectation.names = names.split(separator: "|").map { $0.replacingOccurrences(of: "_", with: " ") }
            }
            if let within = options["within"] { expectation.within = try seconds(within) }
            if let hold = options["hold"] { expectation.hold = try seconds(hold) }
            let known: Set<String> = ["names", "within", "hold"]
            if let unknown = options.keys.first(where: { !known.contains($0) }) {
                throw fail("unknown option \"\(unknown)\"")
            }
            return .expectLobby(expectation)
        case "delay-reading":
            return .delayReading(try seconds(rest))
        case "permission":
            guard ["missing", "normal"].contains(rest) else { throw fail("permission is missing or normal") }
            return .permission(missing: rest == "missing")
        case "front":
            guard ["yes", "no"].contains(rest) else { throw fail("front is yes or no") }
            return .front(rest == "yes")
        case "level":
            guard let level = Int(rest), (1...18).contains(level) else { throw fail("level is 1 to 18") }
            return .api(.level(level))
        case "api":
            let pieces = rest.split(separator: " ", maxSplits: 1).map(String.init)
            switch pieces.first {
            case "refuse": return .api(.refuse)
            case "resume": return .api(.resume)
            case "timeout": return .api(.timeout)
            case "malformed": return .api(.malformed)
            case "http":
                guard pieces.count == 2, let status = Int(pieces[1]), (400...599).contains(status) else { throw fail("api http needs a status from 400 to 599") }
                return .api(.http(status))
            case "game":
                let options = try options(pieces.count == 2 ? pieces[1] : "")
                guard let champion = options["champion"], let level = options["level"].flatMap(Int.init) else {
                    throw fail("api game needs champion= and level=")
                }
                return .api(.game(champion: champion, level: level, mode: options["mode"] ?? "KIWI"))
            default:
                throw fail("unknown api answer \"\(rest)\"")
            }
        case "scene":
            let pieces = rest.split(separator: " ", maxSplits: 1).map(String.init)
            let argument = pieces.count == 2 ? pieces[1] : ""
            switch pieces.first {
            case "shop": return .scene(.shop)
            case "combat": return .scene(.combat)
            case "picker":
                let names = try names(argument)
                guard (3...4).contains(names.count) else { throw fail("a picker has three or four cards") }
                return .scene(.picker(names))
            case "unreadable":
                let inner = argument.split(separator: " ", maxSplits: 1).map(String.init)
                guard inner.count == 2, let index = Int(inner[0]) else {
                    throw fail("scene unreadable needs a slot index and card names")
                }
                let names = try names(inner[1])
                guard (3...4).contains(names.count) else { throw fail("a picker has three or four cards") }
                guard names.indices.contains(index) else { throw fail("slot outside the picker") }
                return .scene(.unreadable(index: index, names: names))
            case "scoreboard":
                let halves = argument.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
                guard halves.count == 2, !halves[0].isEmpty else { throw fail("scene scoreboard needs \"name ; name | name\"") }
                return .scene(.scoreboard(sentence: halves[0], stacked: try names(halves[1])))
            default:
                throw fail("unknown scene \"\(rest)\"")
            }
        case "expect":
            let options = try options(rest)
            guard let overlay = options["overlay"], ["shown", "hidden"].contains(overlay) else {
                throw fail("expect needs overlay=shown or overlay=hidden")
            }
            var expectation = ScenarioStep.Expectation(overlayShown: overlay == "shown")
            if let phase = options["phase"] {
                guard let value = GamePhase(rawValue: phase) else { throw fail("unknown phase \"\(phase)\"") }
                expectation.phase = value
            }
            expectation.champion = options["champion"]
            if let within = options["within"] { expectation.within = try seconds(within) }
            if let hold = options["hold"] { expectation.hold = try seconds(hold) }
            let known: Set = ["overlay", "phase", "champion", "within", "hold"]
            if let unknown = options.keys.first(where: { !known.contains($0) }) {
                throw fail("unknown option \"\(unknown)\"")
            }
            return .expect(expectation)
        default:
            throw fail("unknown step \"\(word)\"")
        }
    }
}

import CoreGraphics
import XCTest
@testable import Mayhem
@testable import MayhemCore

final class ScenarioTests: XCTestCase {
    private func steps(_ script: String, _ variables: [String: String] = [:]) throws -> [ScenarioStep] {
        try Scenario.parse(script, variables: variables).lines.map(\.step)
    }

    private func error(_ script: String, _ variables: [String: String] = [:]) -> ScenarioError? {
        do {
            _ = try Scenario.parse(script, variables: variables)
            return nil
        } catch {
            return error as? ScenarioError
        }
    }

    func testCommentsAndBlankLinesAreSkippedAndLineNumbersKept() throws {
        let scenario = try Scenario.parse("# start\n\n  wait 2\n# more\nfront no\n")
        XCTAssertEqual(scenario.lines.map(\.number), [3, 5])
        XCTAssertEqual(scenario.lines.map(\.text), ["wait 2", "front no"])
        XCTAssertEqual(scenario.lines.map(\.step), [.wait(2), .front(false)])
    }

    func testWindowSteps() throws {
        XCTAssertEqual(try steps("size 1280x720\nsize? 1920x1080\nmove 60,-40"), [
            .size(CGSize(width: 1280, height: 720), optional: false),
            .size(CGSize(width: 1920, height: 1080), optional: true),
            .move(CGSize(width: 60, height: -40)),
        ])
    }

    func testAPISteps() throws {
        XCTAssertEqual(try steps("api refuse\napi timeout\napi malformed\napi http 404\napi resume\nlevel 7"), [
            .api(.refuse), .api(.timeout), .api(.malformed), .api(.http(404)), .api(.resume), .api(.level(7)),
        ])
        XCTAssertEqual(try steps("api game champion=Ahri level=1"), [.api(.game(champion: "Ahri", level: 1, mode: "KIWI"))])
        XCTAssertEqual(
            try steps("api game champion=Miss_Fortune level=3 mode=CLASSIC"),
            [.api(.game(champion: "Miss Fortune", level: 3, mode: "CLASSIC"))]
        )
    }

    func testSceneSteps() throws {
        XCTAssertEqual(try steps("scene shop\nscene combat"), [.scene(.shop), .scene(.combat)])
        XCTAssertEqual(try steps("scene picker Eureka | It's Critical | Get Excited!"), [
            .scene(.picker(["Eureka", "It's Critical", "Get Excited!"])),
        ])
        XCTAssertEqual(try steps("scene unreadable 1 A | B | C"), [.scene(.unreadable(index: 1, names: ["A", "B", "C"]))])
        XCTAssertEqual(try steps("scene scoreboard Eureka ; Deft | Typhoon"), [
            .scene(.scoreboard(sentence: "Eureka", stacked: ["Deft", "Typhoon"])),
        ])
    }

    func testOtherSteps() throws {
        XCTAssertEqual(try steps("section Offer at level 3\ndelay-reading 6.5\npermission missing\npermission normal\nfront yes"), [
            .section("Offer at level 3"), .delayReading(6.5), .permission(missing: true), .permission(missing: false), .front(true),
        ])
    }

    func testExpectations() throws {
        XCTAssertEqual(try steps("expect overlay=hidden"), [.expect(.init(phase: nil, overlayShown: false))])
        XCTAssertEqual(
            try steps("expect phase=picker overlay=shown champion=Miss_Fortune within=8 hold=2"),
            [.expect(.init(phase: .picker, overlayShown: true, champion: "Miss Fortune", within: 8, hold: 2))]
        )
    }

    func testVariablesAreFilledIn() throws {
        let variables = ["a1": "Eureka", "a2": "Deft", "a12": "Typhoon", "c1": "Ahri"]
        XCTAssertEqual(try steps("scene picker $a1 | $a2 | $a12", variables), [.scene(.picker(["Eureka", "Deft", "Typhoon"]))])
        XCTAssertEqual(try steps("api game champion=$c1 level=1", variables), [.api(.game(champion: "Ahri", level: 1, mode: "KIWI"))])
    }

    func testMistakesNameTheLine() {
        XCTAssertEqual(error("wait 1\nscene picker $a9 | B | C")?.line, 2)
        XCTAssertEqual(error("scene picker $a9 | B | C")?.message, "unknown variable $a9")
        XCTAssertEqual(error("dance")?.message, "unknown step \"dance\"")
        XCTAssertNotNil(error("scene picker A | B"))
        XCTAssertNil(error("scene unreadable 3 A | B | C | D"))
        XCTAssertNotNil(error("scene picker A | B | C | D | E"))
        XCTAssertNotNil(error("scene unreadable 3 A | B | C"))
        XCTAssertNotNil(error("scene theatre"))
        XCTAssertNotNil(error("size 12x10"))
        XCTAssertNotNil(error("api http 200"))
        XCTAssertNotNil(error("api game level=1"))
        XCTAssertNotNil(error("level 30"))
        XCTAssertNotNil(error("expect phase=picker"))
        XCTAssertNotNil(error("expect overlay=shown phase=dancing"))
        XCTAssertNotNil(error("expect overlay=shown colour=red"))
        XCTAssertNotNil(error("wait soon"))
        XCTAssertNotNil(error("front maybe"))
    }

    func testStandardScriptParsesWithACastFromTheBundledNotes() throws {
        let store = try ContentStore.bundled()
        let variables = RehearsalCast.variables(store: store, seed: 1)
        let scenario = try Scenario.parse(RehearsalScript.standard, variables: variables)

        let names = scenario.lines.flatMap { line -> [String] in
            switch line.step {
            case .scene(.picker(let names)), .scene(.unreadable(_, let names)): return names
            case .scene(.scoreboard(let sentence, let stacked)): return [sentence] + stacked
            default: return []
            }
        }
        XCTAssertFalse(names.isEmpty)
        for name in Set(names) {
            XCTAssertNotNil(store.augments.first { $0.name == name }, name)
        }
        let levels = scenario.lines.compactMap { line -> Int? in
            if case .api(.level(let level)) = line.step { return level } else { return nil }
        }
        XCTAssertEqual(levels, [3, 7, 11, 3])
        let sizes = scenario.lines.compactMap { line -> String? in
            if case .size(let size, _) = line.step { return "\(Int(size.width))x\(Int(size.height))" } else { return nil }
        }
        XCTAssertEqual(sizes, ["1280x720", "1440x900", "1024x768", "1720x720", "1920x1080", "1280x720"])
        let games = scenario.lines.compactMap { line -> String? in
            if case .api(.game(let champion, _, _)) = line.step { return champion } else { return nil }
        }
        // The optional high-resolution stage may be skipped on a laptop.
        var skipping = false
        var checksFit = false
        for line in scenario.lines {
            if case .size(_, let optional) = line.step { skipping = optional }
            if case .checkFit = line.step { checksFit = !skipping }
        }
        XCTAssertTrue(checksFit)
        XCTAssertEqual(games.count, 2)
        XCTAssertNotEqual(games[0], games[1])
    }

    func testCastIsRepeatableAndChangesWithTheSeed() throws {
        let store = try ContentStore.bundled()
        let first = RehearsalCast.variables(store: store, seed: 42)
        XCTAssertEqual(first, RehearsalCast.variables(store: store, seed: 42))
        XCTAssertEqual(first.count, RehearsalScript.champions + RehearsalScript.augments + RehearsalScript.lobbyChampions)
        XCTAssertEqual(Set(first.values).count, first.count, "no champion or augment is used twice")
        XCTAssertTrue((1...20).contains { RehearsalCast.variables(store: store, seed: $0) != first })
    }

    func testReportLatencyAndSummary() {
        XCTAssertEqual(RehearsalReport.latency("x", [900, 100, 500]), .init(kind: "x", count: 3, medianMs: 500, worstMs: 900, p95Ms: 900))
        XCTAssertEqual(RehearsalReport.latency("x", Array(1...20)).p95Ms, 19)
        XCTAssertEqual(RehearsalReport.latency("x", []), .init(kind: "x", count: 0, medianMs: 0, worstMs: 0))
    }
}

final class RehearsalJudgeTests: XCTestCase {
    private let before: [String?] = ["a", "b", "c"]
    private let stage: [String?] = ["x", nil, "c"]

    func testEachColumnMayLagOnlyWhileTheAllowanceLasts() {
        XCTAssertTrue(Rehearsal.agrees(["x", nil, "c"], with: stage, before: before, beforeAllowed: false))
        XCTAssertTrue(Rehearsal.agrees(["x", nil, nil], with: stage, before: before, beforeAllowed: false), "an unread column is not wrong")
        XCTAssertFalse(Rehearsal.agrees(["a", nil, "c"], with: stage, before: before, beforeAllowed: false))
        XCTAssertTrue(Rehearsal.agrees(["a", "b", nil], with: stage, before: before, beforeAllowed: true))
        XCTAssertFalse(Rehearsal.agrees(["x", "b", "c"], with: stage, before: before, beforeAllowed: false), "a covered card keeps no old note")
        XCTAssertFalse(Rehearsal.agrees(["z", nil, "c"], with: stage, before: before, beforeAllowed: true), "never a card from neither offer")
    }

    func testNothingOnStageAllowsOnlyTheOldOffer() {
        XCTAssertTrue(Rehearsal.agrees(["a", "b", "c"], with: nil, before: before, beforeAllowed: true))
        XCTAssertFalse(Rehearsal.agrees(["a", "b", "c"], with: nil, before: before, beforeAllowed: false))
        XCTAssertFalse(Rehearsal.agrees(["a", "b", "z"], with: nil, before: before, beforeAllowed: true))
    }
}

final class LobbyScenarioTests: XCTestCase {
    func testLobbyStepsParse() throws {
        let script = """
        lobby show Ahri | Miss_Fortune ; Jinx | Lux
        lobby show Ahri ;
        lobby page Ahri | Jinx
        lobby front no
        lobby close
        expect-lobby shown names=Ahri|Miss_Fortune within=8 hold=2
        expect-lobby hidden
        """
        let steps = try Scenario.parse(script).lines.map(\.step)
        XCTAssertEqual(steps[0], .lobby(.show(team: ["Ahri", "Miss Fortune"], bench: ["Jinx", "Lux"])))
        XCTAssertEqual(steps[1], .lobby(.show(team: ["Ahri"], bench: [])))
        XCTAssertEqual(steps[2], .lobby(.page(["Ahri", "Jinx"])))
        XCTAssertEqual(steps[3], .lobby(.front(false)))
        XCTAssertEqual(steps[4], .lobby(.close))
        XCTAssertEqual(steps[5], .expectLobby(.init(shown: true, names: ["Ahri", "Miss Fortune"], within: 8, hold: 2)))
        XCTAssertEqual(steps[6], .expectLobby(.init(shown: false)))
        XCTAssertThrowsError(try Scenario.parse("lobby show ; Jinx"))
        XCTAssertThrowsError(try Scenario.parse("lobby dance"))
        XCTAssertThrowsError(try Scenario.parse("expect-lobby maybe"))
        XCTAssertThrowsError(try Scenario.parse("expect-lobby shown rows=3"))
    }

    func testStandardScriptCoversChampionSelect() throws {
        let store = try ContentStore.bundled()
        let variables = RehearsalCast.variables(store: store, seed: 7)
        let scenario = try Scenario.parse(RehearsalScript.standard, variables: variables)
        let sections: [String] = scenario.lines.compactMap { line in
            if case let .section(name) = line.step { return name }
            return nil
        }
        XCTAssertTrue(sections.contains("Champion select: lobby appears"))
        XCTAssertTrue(sections.contains("Champion select: handoff to the game"))
        let lobbyNames: [String] = (1...RehearsalScript.lobbyChampions).compactMap { variables["l\($0)"] }
        XCTAssertEqual(Set(lobbyNames).count, RehearsalScript.lobbyChampions)
        XCTAssertTrue(lobbyNames.allSatisfy { $0.count <= 8 })
    }
}

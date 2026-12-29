import XCTest
@testable import MayhemCore

final class DiagnosticsTests: XCTestCase {
    private final class Clock: @unchecked Sendable {
        var now: TimeInterval = 1000
    }

    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("mayhem-diagnostics-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func log(_ clock: Clock, file: URL? = nil) -> DiagnosticsLog {
        DiagnosticsLog(file: file, launchDate: Date(timeIntervalSince1970: 1_800_000_000), clock: { clock.now })
    }

    func testReportHasHeaderAndOneLinePerEvent() {
        let clock = Clock()
        let log = log(clock)
        log.record(.versions(app: DiagnosticVersion(0, 1, 0), contentPatch: DiagnosticVersion("16.24"), os: DiagnosticVersion(26, 5, 0)))
        clock.now += 1.5
        log.record(.permission(.granted))
        log.record(.api(outcome: .httpError(404), latencyMs: 12, trust: .loopbackOnly))
        log.record(.phase(from: .noGame, to: .inGame))
        log.record(.gameMode(.kiwi))
        log.record(.capture(windowWidth: 1920, windowHeight: 1080, pixelWidth: 3840, pixelHeight: 2160, scale: 2, onScreen: true, frontmost: false))
        log.record(.ocr(durationMs: 180, lines: 14, slots: 3, lowest: .high))
        log.record(.overlay(shown: true, reason: .newOffer, cards: 3))
        log.record(.readingDiscarded(.stale))
        log.record(.failure(.captureFailed(-3801)))

        XCTAssertEqual(log.report(), """
        Mayhem diagnostics, launched 2027-01-15T08:00:00Z
        events kept: 10 of the last 400
        +00000.000 versions app=0.1.0 content=16.24 os=26.5.0
        +00001.500 permission granted
        +00001.500 api httpError(404) 12ms trust=loopbackOnly
        +00001.500 phase noGame -> inGame
        +00001.500 mode kiwi
        +00001.500 capture window=1920x1080pt pixels=3840x2160 scale=2.00 onScreen=true frontmost=false
        +00001.500 ocr 180ms lines=14 slots=3 lowest=high heading=false unreadable=0
        +00001.500 overlay show reason=newOffer cards=3
        +00001.500 discarded reading reason=stale
        +00001.500 failure captureFailed(-3801)

        """)
    }

    func testFourCardReadAndGradeCoverageUseCountsOnly() {
        let log = log(Clock())
        log.record(.ocr(durationMs: 72, lines: 5, slots: 4, lowest: .high))
        log.record(.suggestion(elapsedMs: 140, champion: 2, overall: 1, missing: 1))
        XCTAssertTrue(log.report().contains("slots=4"))
        XCTAssertTrue(log.report().contains("suggestion captureToPanel=140ms champion=2 overall=1 missing=1"))
    }

    func testKeepsOnlyTheLast400Events() {
        let clock = Clock()
        let log = log(clock)
        for index in 0..<1000 {
            clock.now += 10
            log.record(.ocr(durationMs: index, lines: 1, slots: 0, lowest: .none))
        }
        let lines = log.report().split(separator: "\n")
        XCTAssertEqual(lines.count, 402)
        XCTAssertTrue(lines[1].hasPrefix("events kept: 400"))
        XCTAssertTrue(lines[2].contains("ocr 600ms"))
        XCTAssertTrue(lines.last!.contains("ocr 999ms"))
    }

    func testIdenticalConsecutiveEventsCollapse() {
        let clock = Clock()
        let log = log(clock)
        for _ in 0..<500 {
            clock.now += 0.1
            log.record(.failure(.permissionMissing))
        }
        log.record(.permission(.denied))
        let lines = log.report().split(separator: "\n")
        XCTAssertEqual(lines.count, 4)
        XCTAssertTrue(lines[2].hasSuffix("failure permissionMissing x500"))
    }

    func testRateLimitPerKindPerMinute() {
        let clock = Clock()
        let log = log(clock)
        for index in 0..<50 {
            clock.now += 1
            log.record(.ocr(durationMs: index, lines: 1, slots: 0, lowest: .none))
        }
        log.record(.permission(.granted))
        var report = log.report()
        XCTAssertEqual(report.components(separatedBy: " ocr ").count - 1, DiagnosticsLog.perKindPerMinute)
        XCTAssertTrue(report.contains("rate limited: ocr=\(50 - DiagnosticsLog.perKindPerMinute)"))
        XCTAssertTrue(report.contains("permission granted"))

        clock.now += 61
        log.record(.ocr(durationMs: 7777, lines: 1, slots: 0, lowest: .none))
        report = log.report()
        XCTAssertTrue(report.contains("ocr 7777ms"))
    }

    func testFileSinkIsCappedWithOneRotation() throws {
        let clock = Clock()
        let file = directory.appendingPathComponent("diagnostics.log")
        let log = log(clock, file: file)
        for index in 0..<20_000 {
            clock.now += 10
            log.record(.capture(windowWidth: index, windowHeight: 1080, pixelWidth: 3840, pixelHeight: 2160, scale: 2, onScreen: true, frontmost: true))
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        XCTAssertEqual(names, ["diagnostics.log", "diagnostics.log.1"])
        for name in names {
            let data = try Data(contentsOf: directory.appendingPathComponent(name))
            XCTAssertLessThanOrEqual(data.count, DiagnosticsLog.fileLimit)
            XCTAssertTrue(String(decoding: data, as: UTF8.self).hasPrefix("Mayhem diagnostics, launched "))
        }
        let current = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(current.contains("window=19999x1080pt"))
    }

    func testFileRecordsRepeatsAndAppendsAcrossLaunches() throws {
        let clock = Clock()
        let file = directory.appendingPathComponent("diagnostics.log")
        var log = log(clock, file: file)
        log.record([.failure(.noWindow), .failure(.noWindow), .failure(.noWindow), .permission(.granted)])
        log = self.log(clock, file: file)
        log.record(.gameMode(.aram))
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), """
        Mayhem diagnostics, launched 2027-01-15T08:00:00Z
        +00000.000 failure noWindow
                    repeated x3
        +00000.000 permission granted
        Mayhem diagnostics, launched 2027-01-15T08:00:00Z
        +00000.000 mode aram

        """)
    }

    func testThreadSafety() {
        let log = DiagnosticsLog()
        DispatchQueue.concurrentPerform(iterations: 2000) { index in
            log.record(.ocr(durationMs: index, lines: index % 7, slots: index % 4, lowest: .low))
            if index % 100 == 0 {
                _ = log.report()
            }
        }
        XCTAssertLessThanOrEqual(log.report().split(separator: "\n").count, 403)
    }

    func testNothingFromTheGameOrSystemReachesTheReportOrFile() async throws {
        let home = NSHomeDirectory()
        let hostile = [
            "Paper Lantern", "Paper Lantern#TEST", "Quiet Harbor#9921", "\(home)/Library/Secret/file.png", "/Users/someone/Desktop/shot.png",
            "Tin Whistle: I took Jeweled Gauntlet again", "eyJhbGciOiJIUzI1NiJ9.c2VjcmV0LXRva2Vu.abc123", "riot:Xk29fLq8Zt01",
            "Jeweled Gauntlet", "Wukong", "game_character_displayname_MonkeyKing", "Trinity Force",
        ]
        let clock = Clock()
        let file = directory.appendingPathComponent("diagnostics.log")
        let log = log(clock, file: file)
        let store = try ContentStore.bundled()
        let matcher = NameMatcher(augments: store.augments)

        for text in hostile {
            log.record(.gameMode(GameModeKind(gameMode: text)))
            log.record(.versions(app: DiagnosticVersion(text), contentPatch: DiagnosticVersion(text), os: DiagnosticVersion(ProcessInfo.processInfo.operatingSystemVersion)))
            log.record(.ocr(durationMs: 1, lines: 1, slots: 1, lowest: ConfidenceBucket(similarity: matcher.bestMatch(text)?.similarity)))
        }

        let payload = try JSONSerialization.data(withJSONObject: [
            "activePlayer": ["level": 7, "riotId": hostile[1], "summonerName": hostile[0]],
            "allPlayers": [[
                "riotId": hostile[1], "championName": "Wukong", "rawChampionName": hostile[10],
                "items": [["displayName": "Trinity Force"], ["displayName": hostile[3]]],
            ]],
            "gameData": ["gameMode": hostile[6], "gameTime": 30],
        ])
        var tracker = SessionTracker(pickLevels: store.pickLevels)
        let (state, outcome) = LiveClient.interpret(payload, status: 200)
        log.record(tracker.apiResult(LiveFetch(state: state, outcome: outcome, latencyMs: 9, trust: .pinned), now: 0).events)

        let image = MockPicker.render(.picker(names: ["Jeweled Gauntlet", "Deft", "Eureka"]), size: CGSize(width: 1280, height: 720))
        let detailed = await CardReader.readDetailed(image, matcher: matcher)
        log.record(.ocr(
            durationMs: detailed.stats.durationMs, lines: detailed.stats.lineCount, slots: detailed.stats.matchedSlots,
            lowest: ConfidenceBucket(similarity: detailed.stats.lowestSimilarity)
        ))
        log.record(.capture(windowWidth: 1280, windowHeight: 720, pixelWidth: image.width, pixelHeight: image.height, scale: 1, onScreen: true, frontmost: true))
        log.record(tracker.reading(detailed.reading, generation: 1, now: 1).events)
        log.record(tracker.captureFailed(.captureFailed(-3801), generation: 2, now: 2).events)
        log.record(tracker.apiResult(LiveFetch(state: .noGame, outcome: LiveClient.outcome(for: URLError(.timedOut)), latencyMs: 1500), now: 30).events)
        log.record([.failure(.contentLoadFailed), .failure(.noWindow), .permission(.denied)])

        let fileText = try String(contentsOf: file, encoding: .utf8)
        let report = log.report()
        XCTAssertTrue(report.contains("overlay show reason=newOffer cards=3"), report)
        XCTAssertTrue(report.contains("mode other"))

        let secrets = hostile + store.augments.map(\.name).filter { $0.count > 5 } + store.champions.map(\.name).filter { $0.count > 4 }
            + ["/Users/", home, NSUserName(), "TEST", "9921", "MonkeyKing", "Lantern", "Harbor", "secret", "eyJ", ".png"]
        for output in [report, fileText] {
            for secret in secrets where !secret.isEmpty {
                XCTAssertFalse(output.localizedCaseInsensitiveContains(secret), "leaked \"\(secret)\"")
            }
        }

        let allowed = try NSRegularExpression(pattern: #"^(Mayhem diagnostics, launched [0-9TZ:\-]+|events kept: \d+ of the last \d+|rate limited: [a-z=0-9 ]+|\+\d+\.\d{3} [A-Za-z0-9 =>().\-]+|\s+repeated x\d+)$"#)
        for line in (report + fileText).split(separator: "\n") {
            let line = String(line)
            XCTAssertNotNil(allowed.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)), line)
        }
    }

    func testVersionParsingAcceptsOnlyDottedNumbers() {
        XCTAssertEqual(DiagnosticVersion("16.24")?.parts, [16, 24])
        XCTAssertEqual(DiagnosticVersion("1.2.3.4")?.parts, [1, 2, 3, 4])
        for text in ["", "16.24-beta", "v1.0", "1.2.3.4.5", "1..2", "Paper Lantern", "1.999999", "-1.0", "٣.١"] {
            XCTAssertNil(DiagnosticVersion(text), text)
        }
    }

    func testGameModeAndConfidenceBuckets() {
        XCTAssertEqual(["KIWI", "kiwi", "ARAM", "CHERRY", "CLASSIC", "PRACTICETOOL", ""].map(GameModeKind.init(gameMode:)), [.kiwi, .kiwi, .aram, .cherry, .classic, .other, .other])
        XCTAssertEqual([nil, 1, 0.95, 0.9, 0.5].map(ConfidenceBucket.init(similarity:)), [.none, .exact, .high, .medium, .low])
    }
}

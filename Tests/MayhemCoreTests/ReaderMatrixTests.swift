import XCTest
@testable import MayhemCore

final class ReaderMatrixTests: XCTestCase {
    private static let sizes = [(1280, 720), (1920, 1080), (2560, 1440), (1440, 900), (1024, 768), (2560, 1080)]
    private static let scales: [CGFloat] = [1, 2]
    private static let shifts = [CGSize(width: 0.04, height: 0.05), CGSize(width: -0.04, height: -0.05), CGSize(width: 0.03, height: -0.06), CGSize(width: -0.03, height: 0.08)]
    private static let offers = [
        ["Get Excited!", "Big Brain", "Blunt Force"],
        ["Stats!", "Stats on Stats!", "Stats on Stats on Stats!"],
        ["Transmute: Gold", "Transmute: Prismatic", "Transmute: Chaos"],
        ["Scoped Weapons", "Scopier Weapons", "Scopiest Weapons"],
        ["Upgrade Sword of Blossoming Dawn", "I'm a Baby Kitty Where is Mama", "Bounce of the Poro King"],
        ["Bread And Butter", "Bread and Cheese", "Bread And Jam"],
        ["Recursion", "Infinite Recursion", "Ultimate Recursion"],
        ["Jeweled Gauntlet", "Jeweled Bracelet", "It's Critical"],
        ["Courage of the Colossus", "Empowered By The Faithful", "Stuck In Here With Me"],
        ["Upgrade Infinity Edge", "Upgrade Ravenous Hydra", "Upgrade Sundered Sky"],
        ["Deft", "RISE", "BONK!"],
        ["ADAPt", "escAPADe", "FireFox"],
        ["Can't Touch This", "Don't Blink", "Light 'Em Up!"],
        ["No Mana, No Problem", "Take'em Down Down Down", "Third Times the Harm"],
        ["Mountain Soul", "Ocean Soul", "Infernal Soul"],
        ["Pursuit of Haste", "Pursuit of Power", "Rite of Ascension"],
        ["Pin Cushion", "Porcupine", "Pinball"],
        ["Wee Woo Wee Woo", "Squishy Slappy Grab", "Lil' Extra Help"],
        ["Double Tap", "Double Time", "Dual Wield"],
        ["Upgrade: Zz'Rot Portal", "Yowch, My Coins!", "Don't Stop Cleavin'"],
        ["BEES!!!", "Bouncing Bees", "CRIMSON COBALT"],
        ["Flash 2", "Terrain'd", "Twin Fire"],
        ["Ultimate Unstoppable", "Ultimate Revolution", "Ultimate Awakening"],
        ["HEAVY", "POWER", "DOOM"],
    ]

    private struct Tally {
        var misses = 0
        var wrong = 0
        var falsePositives = 0

        mutating func picker(_ read: [String], expected: [String]) -> String? {
            if read == expected { return nil }
            if read.contains(where: { !expected.contains($0) }) || read != expected.filter(read.contains) {
                wrong += 1
                return "WRONG"
            }
            misses += 1
            return "MISS"
        }

        static func + (a: Tally, b: Tally) -> Tally {
            Tally(misses: a.misses + b.misses, wrong: a.wrong + b.wrong, falsePositives: a.falsePositives + b.falsePositives)
        }
    }

    /// Runs our reader, the upstream rules on the same recognised lines, and the upstream
    /// quick title-band pass, over every size, scale, offer and negative scene.
    func testPickerAndNegativeScenesAcrossSizesAndScales() async throws {
        let store = try ContentStore.bundled()
        let matcher = NameMatcher(augments: store.augments)
        let catalog = WexiUpstream.Catalog(names: matcher.names)
        let offers = try Self.offers.map { try $0.map { try XCTUnwrap(matcher.match($0), $0).id } }
        XCTAssertEqual(Set(offers.flatMap { $0 }).count, offers.count * 3)
        let upstreamIDs: ([Int]) -> [String] = { $0.map { matcher.match(catalog.names[$0])?.id ?? "?" } }

        let shopItems = ["Ultra Hydra"] + stride(from: 0, to: store.items.count, by: 9).map { store.items[$0] }
        let negatives: [(String, MockPicker.Scene)] = [
            ("shop", .shop(items: shopItems)),
            ("combat", .combat),
            ("scoreboard", .scoreboard(sentenceAugment: "Jeweled Gauntlet", stacked: ["Blunt Force", "Typhoon"])),
        ]

        var table = ["size@scale        pickers  misses  wrong  negatives  false+  median ms  worst ms"]
        var problems: [String] = []
        var allTimes: [Int] = []
        var pickers = 0
        var negativeCount = 0
        var ours = Tally()
        var sameLines = Tally()
        var quickBand = Tally()

        for (width, height) in Self.sizes {
            for scale in Self.scales {
                let size = CGSize(width: width, height: height)
                let label = "\(width)x\(height)@\(Int(scale))x"
                var times: [Int] = []
                var here = Tally()
                var scenes = 0

                for (index, ids) in offers.enumerated() {
                    for offset in [CGSize.zero, Self.shifts[index % Self.shifts.count]] {
                        let image = MockPicker.render(.picker(names: Self.offers[index]), size: size, scale: scale, offset: offset)
                        let started = DispatchTime.now().uptimeNanoseconds
                        let lines = await CardReader.recognise(image, customWords: matcher.names + WexiSlots.headings, band: CardReader.band)
                        let read = CardReader.picker(in: lines, matcher: matcher)?.reading.cards.map(\.augmentID) ?? []
                        times.append(Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000))
                        scenes += 1
                        let place = "\(label) shift \(offset.width),\(offset.height) \(Self.offers[index])"
                        if let kind = here.picker(read, expected: ids) {
                            problems.append("ours \(kind) \(place) read as \(read)")
                        }
                        let theirs = upstreamIDs(WexiUpstream.visibleCards(lines: WexiUpstream.lines(from: lines), catalog: catalog))
                        if let kind = sameLines.picker(theirs, expected: ids) {
                            problems.append("upstream rules \(kind) \(place) read as \(theirs)")
                        }
                        let quick = upstreamIDs(WexiUpstream.visibleCards(lines: WexiUpstream.fastCardTitleLines(image: image, catalog: catalog), catalog: catalog))
                        if let kind = quickBand.picker(quick, expected: ids) {
                            problems.append("upstream quick band \(kind) \(place) read as \(quick)")
                        }
                    }
                }
                for (name, scene) in negatives {
                    let image = MockPicker.render(scene, size: size, scale: scale)
                    let started = DispatchTime.now().uptimeNanoseconds
                    let lines = await CardReader.recognise(image, customWords: matcher.names + WexiSlots.headings, band: CardReader.band)
                    let found = CardReader.picker(in: lines, matcher: matcher)
                    times.append(Int((DispatchTime.now().uptimeNanoseconds - started) / 1_000_000))
                    if let found {
                        here.falsePositives += 1
                        problems.append("ours FALSE POSITIVE \(label) \(name) read as \(found.reading.cards.map(\.augmentID))")
                    }
                    let theirs = WexiUpstream.visibleCards(lines: WexiUpstream.lines(from: lines), catalog: catalog)
                    if !theirs.isEmpty {
                        sameLines.falsePositives += 1
                        problems.append("upstream rules FALSE POSITIVE \(label) \(name) read as \(upstreamIDs(theirs))")
                    }
                    let quick = WexiUpstream.visibleCards(lines: WexiUpstream.fastCardTitleLines(image: image, catalog: catalog), catalog: catalog)
                    if !quick.isEmpty {
                        quickBand.falsePositives += 1
                        problems.append("upstream quick band FALSE POSITIVE \(label) \(name) read as \(upstreamIDs(quick))")
                    }
                }

                times.sort()
                allTimes += times
                pickers += scenes
                negativeCount += negatives.count
                ours = ours + here
                table.append(Self.row(label, scenes, here.misses, here.wrong, negatives.count, here.falsePositives, times[times.count / 2], times.last ?? 0))
            }
        }
        allTimes.sort()
        table.append(Self.row("total", pickers, ours.misses, ours.wrong, negativeCount, ours.falsePositives, allTimes[allTimes.count / 2], allTimes.last ?? 0))
        let comparison: [String] = [
            "rules                      pickers  misses  wrong  negatives  false+",
            Self.row("ours", pickers, ours.misses, ours.wrong, negativeCount, ours.falsePositives, width: 26),
            Self.row("upstream, same lines", pickers, sameLines.misses, sameLines.wrong, negativeCount, sameLines.falsePositives, width: 26),
            Self.row("upstream, quick band", pickers, quickBand.misses, quickBand.wrong, negativeCount, quickBand.falsePositives, width: 26),
        ]
        let report: [String] = [
            "",
            "OCR matrix (slot geometry, nominal and shifted layouts)",
            table.joined(separator: "\n"),
            "",
            "Comparison with the upstream rules",
            comparison.joined(separator: "\n"),
            "",
            problems.joined(separator: "\n"),
            "",
        ]
        print(report.joined(separator: "\n"))

        XCTAssertEqual(ours.wrong, 0)
        XCTAssertEqual(ours.falsePositives, 0)
        XCTAssertEqual(ours.misses, 0)
    }

    private static func row(_ label: String, _ values: Int..., width: Int = 17) -> String {
        let widths = [7, 7, 6, 10, 7, 10, 9]
        return label.padding(toLength: width, withPad: " ", startingAt: 0)
            + zip(values, widths).map { String($0).leftPadded(to: $1) }.joined(separator: " ")
    }

    /// Every augment name, three to a picker, at the in-between scales a scaled Mac display captures at.
    /// A name that wraps onto two lines is the hard case: its two lines come back with different heights.
    func testEveryNameAtInBetweenScales() async throws {
        let store = try ContentStore.bundled()
        let matcher = NameMatcher(augments: store.augments)
        let names = store.augments.filter { !$0.variantOnly && !$0.name.isEmpty }.map(\.name).sorted()
        let offers: [[String]] = stride(from: 0, to: names.count - 2, by: 3).map { Array(names[$0..<$0 + 3]) }
        let sizes: [CGSize] = [CGSize(width: 1440, height: 900), CGSize(width: 1280, height: 720), CGSize(width: 1024, height: 768)]
        let scales: [CGFloat] = [1.5, 1.6]
        var missed: [String] = []
        var wrong: [String] = []
        var pickers = 0
        for size in sizes {
            for scale in scales {
                for offer in offers {
                    let image = MockPicker.render(.picker(names: offer), size: size, scale: scale)
                    let reading = await CardReader.read(image, matcher: matcher)
                    let read: [String] = (reading?.cards ?? []).compactMap { store.augment(id: $0.augmentID)?.name }
                    pickers += 1
                    let label = "\(Int(size.width))x\(Int(size.height))@\(scale)"
                    for name in read where !offer.contains(name) {
                        wrong.append("\(label) \(name)")
                    }
                    for name in offer where !read.contains(name) {
                        missed.append("\(label) \(name)")
                    }
                }
            }
        }
        print("in-between scales: \(pickers) pickers, \(missed.count) names missed, \(wrong.count) wrong")
        print(missed.joined(separator: "\n"))
        XCTAssertEqual(wrong, [])
        XCTAssertEqual(missed, [])
    }
}

private extension String {
    func leftPadded(to width: Int) -> String {
        String(repeating: " ", count: max(0, width - count)) + self
    }
}

import CoreGraphics
import XCTest
@testable import MayhemCore

final class BenchReaderTests: XCTestCase {
    /// A made-up portrait: blocks of colour from a seed, different for every seed.
    private func portrait(_ seed: UInt64, size: Int = 120) -> CGImage {
        let context = CGContext(
            data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        var state = seed &* 6364136223846793005 &+ 1442695040888963407
        func next() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((state >> 33) % 1000) / 1000
        }
        let cells = 5
        let cell = CGFloat(size) / CGFloat(cells)
        for row in 0..<cells {
            for column in 0..<cells {
                context.setFillColor(red: next(), green: next(), blue: next(), alpha: 1)
                context.fill(CGRect(x: CGFloat(column) * cell, y: CGFloat(row) * cell, width: cell, height: cell))
            }
        }
        return context.makeImage()!
    }

    /// A client window with portraits in the given bench slots, drawn a little darker than the icons, as the client does.
    private func lobby(_ bench: [Int: CGImage], width: Int = 1280, height: Int = 720) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        )!
        context.setFillColor(red: 0.02, green: 0.04, blue: 0.08, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (slot, image) in bench {
            let rect = BenchReader.slotRect(slot)
            // Core Graphics counts from the bottom; the reader's fractions count from the top.
            let frame = CGRect(
                x: rect.minX * CGFloat(width), y: (1 - rect.maxY) * CGFloat(height),
                width: rect.width * CGFloat(width), height: rect.height * CGFloat(height)
            )
            context.draw(image, in: frame)
            context.setFillColor(red: 0, green: 0, blue: 0, alpha: 0.25)
            context.fill(frame)
        }
        return context.makeImage()!
    }

    private func icons(_ count: Int) -> [String: CGImage] {
        Dictionary(uniqueKeysWithValues: (0..<count).map { ("Champ\($0)", portrait(UInt64($0 + 1))) })
    }

    func testBenchedChampionsAreNamedFromTheirPicturesLeftToRight() throws {
        let all = icons(40)
        let prints = all.compactMapValues(BenchReader.print(ofIcon:))
        XCTAssertEqual(prints.count, 40)
        for size in [(1280, 720), (1600, 900), (2041, 1148)] {
            let image = lobby([0: all["Champ7"]!, 1: all["Champ31"]!, 4: all["Champ2"]!], width: size.0, height: size.1)
            let found = BenchReader.read(image, icons: prints)
            XCTAssertEqual(found.map(\.championID), ["Champ7", "Champ31", "Champ2"], "\(size)")
            XCTAssertEqual(found.first?.box, BenchReader.slotRect(0))
        }
    }

    func testEmptySlotsAndUnknownPicturesAreLeftOut() {
        let all = icons(40)
        var prints = all.compactMapValues(BenchReader.print(ofIcon:))
        XCTAssertEqual(BenchReader.read(lobby([:]), icons: prints), [], "an empty bench names nobody")
        prints["Champ7"] = nil
        let found = BenchReader.read(lobby([0: all["Champ7"]!, 1: all["Champ3"]!]), icons: prints)
        XCTAssertEqual(found.map(\.championID), ["Champ3"], "a picture with no icon to match is not guessed at")
        XCTAssertEqual(BenchReader.read(lobby([0: all["Champ3"]!]), icons: [:]), [])
    }

    func testTheSameChampionIsNotNamedTwice() {
        let all = icons(10)
        let prints = all.compactMapValues(BenchReader.print(ofIcon:))
        let found = BenchReader.read(lobby([0: all["Champ1"]!, 1: all["Champ1"]!]), icons: prints)
        XCTAssertEqual(found.map(\.championID), ["Champ1"])
    }

    func testTenSlotsSitSideBySideInsideTheWindow() {
        for index in 0..<BenchReader.slots {
            let rect = BenchReader.slotRect(index)
            XCTAssertGreaterThan(rect.minX, 0.27)
            XCTAssertLessThan(rect.maxX, 0.73)
            if index > 0 { XCTAssertGreaterThan(rect.minX, BenchReader.slotRect(index - 1).maxX) }
        }
    }
}

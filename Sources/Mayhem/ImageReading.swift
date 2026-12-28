import CoreGraphics
import Foundation
import ImageIO
import MayhemCore

/// Runs the card reader over a picture the user saved themselves, and prints what it saw.
/// For working out, after a game, why a real picker was or was not read. Nothing is written anywhere.
enum ImageReading {
    static func load(_ path: String) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        return image
    }

    /// The picture at the size the app would have captured it: long edge of 2048 pixels at most.
    static func captureSized(_ image: CGImage, longEdge: CGFloat = 2048) -> CGImage {
        let longest = CGFloat(max(image.width, image.height))
        guard longest > longEdge else { return image }
        let scale = longEdge / longest
        let width = Int((CGFloat(image.width) * scale).rounded())
        let height = Int((CGFloat(image.height) * scale).rounded())
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )
        context?.interpolationQuality = .high
        context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context?.makeImage() ?? image
    }

    static func report(path: String, store: ContentStore) async -> String? {
        guard let original = load(path) else { return nil }
        let image = captureSized(original)
        let matcher = NameMatcher(augments: store.augments)
        let box = TraceBox()
        let detailed = await CardReader.readDetailed(image, matcher: matcher, trace: { box.set($0) })
        var out: [String] = []
        out.append("picture \(original.width)x\(original.height), read at \(image.width)x\(image.height)")
        let stats = detailed.stats
        out.append("read \(stats.durationMs) ms, lines \(stats.lineCount), heading \(stats.headingVisible), matched \(stats.matchedSlots), unreadable \(stats.unreadableSlots)")
        let names = (detailed.reading?.slots ?? []).map { slot -> String in
            switch slot {
            case let .matched(card): return store.augment(id: card.augmentID)?.name ?? card.augmentID
            case .unreadable: return "(unreadable)"
            case .empty: return "(empty)"
            }
        }
        out.append("cards: " + (names.isEmpty ? "no picker found" : names.joined(separator: " | ")))
        if let trace = box.value {
            let lines = trace.rowLines.isEmpty ? trace.lines : trace.rowLines
            out.append("lines in the card area (x, y, width, height as fractions of the picture):")
            for line in lines {
                let place = String(format: "%.3f %.3f %.3f %.3f", line.box.minX, line.box.minY, line.box.width, line.box.height)
                out.append(String(format: "  [%@] conf %.2f%@  %@", place, line.confidence, line.heading ? " heading" : "", line.text))
            }
        }
        let lobby = await ChampSelectReader.readWithLines(image, store: store)
        out.append("")
        if let reading = lobby.reading {
            out.append("champion select: found, bench \(reading.benchVisible), champions: " + reading.champions.map(\.championID).joined(separator: ", "))
            // The bench is matched against whatever champion icons are already on disk; nothing is downloaded here.
            let icons = IconStore(version: store.dataDragonVersion, cacheDirectory: IconCache.cacheDirectory, loader: { _ in throw URLError(.notConnectedToInternet) })
            var prints: [String: BenchReader.Print] = [:]
            for champion in store.champions {
                if let icon = await icons.champion(id: champion.id) { prints[champion.id] = BenchReader.print(ofIcon: icon) }
            }
            out.append("bench (\(prints.count) icons on disk): " + BenchReader.read(image, icons: prints).map(\.championID).joined(separator: ", "))
        } else {
            out.append("champion select: not found")
        }
        out.append("all lines in the picture:")
        for line in lobby.lines {
            let place = String(format: "%.3f %.3f %.3f %.3f", line.box.minX, line.box.minY, line.box.width, line.box.height)
            out.append(String(format: "  [%@] conf %.2f  %@", place, line.confidence, line.text))
        }
        return out.joined(separator: "\n")
    }
}

private final class TraceBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: ReadTrace?

    func set(_ trace: ReadTrace) {
        lock.lock()
        stored = trace
        lock.unlock()
    }

    var value: ReadTrace? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }
}

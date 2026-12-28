// Test-only copy of the upstream recognition rules, kept as close to the original as
// our types allow, so the comparison in docs/WEXI.md can be rerun.
//
// Derived from Wexi-LoL
// https://github.com/Loeraw/Wexi-LoL
// revision 9d13d2cd95f41b6670bbe623002d71e17479de6d (2026-12-13)
// App/RiftCore/Recognition.swift (AugmentRecognition) and
// App/RiftCore/GameFrameRecognition.swift (lines, fastCardTitleLines).
//
// Changes from upstream: the catalogue is a list of English names and results are name
// indexes; only the English headings are kept; lines can be built from our `TextLine`.
//
// MIT License
//
// Copyright (c) 2026 Yi Fang
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
//
// The above copyright notice and this permission notice shall be included in all
// copies or substantial portions of the Software.
//
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
// SOFTWARE.

import CoreGraphics
import Foundation
import Vision
@testable import MayhemCore

enum WexiUpstream {
    /// Centre-based, bottom-left origin, as upstream.
    struct Line {
        let text: String
        let x: Double
        let y: Double
        let width: Double
        let height: Double
        let confidence: Float
    }

    struct Catalog {
        let names: [String]
        let keys: [String]

        init(names: [String]) {
            self.names = names
            self.keys = names.map(normalized)
        }
    }

    static func normalized(_ string: String) -> String {
        string.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().filter { $0.isLetter || $0.isNumber }
    }

    static func match(_ text: String, catalog: Catalog) -> Int? {
        let needle = normalized(text)
        guard needle.count >= 2 else { return nil }
        let exact = catalog.keys.indices.filter { catalog.keys[$0].count >= 2 && catalog.keys[$0] == needle }
        if exact.count == 1 { return exact[0] }
        guard needle.count >= 8, needle.allSatisfy({ $0.isASCII }) else { return nil }
        let near = catalog.keys.indices.filter { catalog.keys[$0].count >= 2 && distance(needle, catalog.keys[$0]) <= 1 }
        return near.count == 1 ? near[0] : nil
    }

    static func choiceScreenVisible(lines: [Line]) -> Bool {
        lines.contains { line in
            let text = normalized(line.text)
            return line.y > 0.25 && ["selectanaugment", "chooseanaugment", "chooseyouraugment"].contains { text.contains($0) }
        }
    }

    private static func distance(_ a: String, _ b: String) -> Int {
        let a = Array(a), b = Array(b)
        guard abs(a.count - b.count) <= 1 else { return 2 }
        var previous = Array(0...b.count)
        for i in a.indices {
            var current = [i + 1] + Array(repeating: 0, count: b.count)
            for j in b.indices {
                current[j + 1] = min(previous[j + 1] + 1, current[j] + 1, previous[j] + (a[i] == b[j] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }

    static func cards(lines: [Line], catalog: Catalog) -> [Int] {
        let candidates: [(Line, Int)] = lines.compactMap { line in
            guard line.confidence >= 0.5, (0.12...0.88).contains(line.x),
                  (0.25...0.85).contains(line.y), line.height >= 0.008,
                  let id = match(line.text, catalog: catalog) else { return nil }
            if line.confidence < 0.65, catalog.keys[id] != normalized(line.text) { return nil }
            return (line, id)
        }
        return row(candidates, sizes: 3...3, separation: 0.13)
    }

    static func visibleCards(lines: [Line], catalog: Catalog) -> [Int] {
        let full = cards(lines: lines, catalog: catalog)
        if !full.isEmpty { return full }
        let heading = choiceScreenVisible(lines: lines)
        let candidates: [(Line, Int)] = lines.compactMap { line in
            guard line.confidence >= 0.5, (0.12...0.88).contains(line.x), (0.18...0.88).contains(line.y), line.height >= 0.008,
                  let id = match(line.text, catalog: catalog), catalog.keys[id] == normalized(line.text) else { return nil }
            return (line, id)
        }
        return row(candidates, sizes: heading ? 1...3 : 2...3, separation: 0.12)
    }

    private static func row(_ candidates: [(Line, Int)], sizes: ClosedRange<Int>, separation: Double) -> [Int] {
        var groups: [[Int]: Bool] = [:]
        for anchor in candidates {
            let row = candidates.filter { abs($0.0.y - anchor.0.y) < 0.045 }.sorted { $0.0.x < $1.0.x }
            var unique: [(Line, Int)] = []
            for item in row where !unique.contains(where: { $0.1 == item.1 }) { unique.append(item) }
            guard sizes.contains(unique.count) else { continue }
            guard (1..<unique.count).allSatisfy({ unique[$0].0.x - unique[$0 - 1].0.x > separation }) else { continue }
            groups[unique.map { $0.1 }] = true
        }
        return groups.count == 1 ? groups.keys.first! : []
    }

    /// Long names may wrap to two lines. Join only nearby lines in the same column.
    static func joiningWrapped(_ original: [Line]) -> [Line] {
        var lines = original
        for upper in original {
            for lower in original where lower.y < upper.y && upper.y - lower.y < max(upper.height, lower.height) * 2.2 && abs(upper.x - lower.x) < 0.035 {
                lines.append(Line(text: upper.text + " " + lower.text, x: upper.x, y: upper.y,
                                  width: max(upper.width, lower.width), height: upper.height,
                                  confidence: min(upper.confidence, lower.confidence)))
            }
        }
        return lines
    }

    static func lines(from ours: [TextLine]) -> [Line] {
        joiningWrapped(ours.map {
            Line(text: $0.text, x: $0.box.midX, y: 1 - $0.box.midY, width: $0.box.width, height: $0.box.height, confidence: $0.confidence)
        })
    }

    /// Upstream's quick pass: the title band only, fast recognition.
    static func fastCardTitleLines(image: CGImage, catalog: Catalog) -> [Line] {
        let rect = CGRect(x: 0.12 * Double(image.width), y: 0.28 * Double(image.height),
                          width: 0.76 * Double(image.width), height: 0.24 * Double(image.height)).integral
        guard let crop = image.cropping(to: rect) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .fast
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        request.customWords = catalog.names
        request.minimumTextHeight = 0.008
        try? VNImageRequestHandler(cgImage: crop, options: [:]).perform([request])
        let found = (request.results ?? []).compactMap { observation -> Line? in
            guard let text = observation.topCandidates(1).first else { return nil }
            let box = observation.boundingBox
            return Line(text: text.string, x: box.midX, y: box.midY, width: box.width, height: box.height, confidence: text.confidence)
        }
        return joiningWrapped(found).map { line in
            Line(text: line.text,
                 x: (rect.minX + line.x * rect.width) / Double(image.width),
                 y: (Double(image.height) - rect.maxY + line.y * rect.height) / Double(image.height),
                 width: line.width * rect.width / Double(image.width),
                 height: line.height * rect.height / Double(image.height), confidence: line.confidence)
        }
    }
}

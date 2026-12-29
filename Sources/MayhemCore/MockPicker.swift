import CoreGraphics
import CoreText
import Foundation

/// What the mock is drawn over. `stress` is a deliberately noisy field of shapes that the reader
/// tests must survive; `calm` is the quiet backdrop the user-facing demo shows.
public enum MockBackdrop: Equatable, Sendable {
    case stress, calm
}

public enum MockPicker {
    public enum Scene: Equatable, Sendable {
        case picker(names: [String])
        case pickerUnreadable(names: [String], unreadable: Int)
        case pickerGarbled(names: [String], garbled: Int)
        case pickerWithoutHeading(names: [String])
        case shop(items: [String])
        case combat
        case afterPick
        case scoreboard(sentenceAugment: String, stacked: [String])
    }

    public static func render(names: [String], size: CGSize) -> CGImage {
        render(.picker(names: names), size: size)
    }

    public static let garbledTitle = "Xqvz Blorptk"

    /// `offset` shifts the picker layout by a fraction of the window, to test off-nominal positions.
    public static func render(
        _ scene: Scene, size: CGSize, scale: CGFloat = 1, offset: CGSize = .zero, backdrop: MockBackdrop = .stress
    ) -> CGImage {
        MockCanvas.draw(size: size, scale: scale, backdrop: backdrop) { canvas in
            canvas.draw(scene, offset: offset, backdrop: backdrop)
        }
    }
}

struct MockCanvas {
    let context: CGContext
    let w: CGFloat
    let h: CGFloat
    private var state: UInt64 = 0x9E37_79B9_7F4A_7C15

    static func draw(size: CGSize, scale: CGFloat, backdrop: MockBackdrop = .stress, _ body: (inout MockCanvas) -> Void) -> CGImage {
        let context = CGContext(
            data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        context.scaleBy(x: scale, y: scale)
        var canvas = MockCanvas(context: context, w: size.width, h: size.height)
        switch backdrop {
        case .stress: canvas.background()
        case .calm: canvas.calmBackground()
        }
        body(&canvas)
        switch backdrop {
        case .stress: canvas.text("SIMULATION", x: 0.012, top: 0.958, width: 0.2, size: 0.016, gray: 0.7)
        case .calm: canvas.simulationTag()
        }
        return context.makeImage()!
    }

    func draw(_ scene: MockPicker.Scene, offset: CGSize, backdrop: MockBackdrop) {
        switch scene {
        case let .picker(names):
            cards(names, offset: offset, compact: backdrop == .calm && names.count == 4)
        case let .pickerUnreadable(names, unreadable):
            cards(names, covered: unreadable, offset: offset)
        case let .pickerGarbled(names, garbled):
            cards(names.enumerated().map { $0 == garbled ? MockPicker.garbledTitle : $1 }, offset: offset)
        case let .pickerWithoutHeading(names):
            cards(names, heading: false, offset: offset)
        case let .shop(items):
            shop(items)
        case .combat:
            combat()
        case .afterPick:
            combat(ambiguousText: false)
        case let .scoreboard(sentenceAugment, stacked):
            scoreboard(sentenceAugment: sentenceAugment, stacked: stacked)
        }
    }

    init(context: CGContext, w: CGFloat, h: CGFloat) {
        self.context = context
        self.w = w
        self.h = h
    }

    private mutating func random() -> CGFloat {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return CGFloat(state >> 40) / CGFloat(1 << 24)
    }

    func rect(x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: x * w, y: (1 - top - height) * h, width: width * w, height: height * h)
    }

    mutating func background() {
        context.setFillColor(gray: 0.06, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        for _ in 0..<700 {
            context.setFillColor(red: 0.1 + random() * 0.3, green: 0.1 + random() * 0.3, blue: 0.1 + random() * 0.35, alpha: 0.35 + random() * 0.4)
            let shape = CGRect(x: random() * w, y: random() * h, width: 4 + random() * w * 0.05, height: 4 + random() * h * 0.06)
            if random() < 0.5 {
                context.fill(shape)
            } else {
                context.fillEllipse(in: shape)
            }
        }
    }

    /// A flat dark field with a soft glow behind the middle: nothing that competes with the notes.
    func calmBackground() {
        context.setFillColor(red: 0.055, green: 0.065, blue: 0.085, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        let colours = [CGColor(red: 0.13, green: 0.16, blue: 0.21, alpha: 1), CGColor(red: 0.055, green: 0.065, blue: 0.085, alpha: 1)] as CFArray
        guard let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: [0, 1]) else { return }
        let centre = CGPoint(x: w / 2, y: h * 0.55)
        context.drawRadialGradient(glow, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: max(w, h) * 0.6, options: [])
    }

    /// A labelled plate in the bottom-left corner, outside every region the readers look at.
    func simulationTag() {
        let plate = rect(x: 0.012, top: 0.94, width: 0.21, height: 0.04)
        context.setFillColor(gray: 1, alpha: 0.08)
        context.addPath(CGPath(roundedRect: plate, cornerWidth: plate.height / 2, cornerHeight: plate.height / 2, transform: nil))
        context.fillPath()
        text("SIMULATION \u{00B7} not the game", x: 0.012, top: 0.949, width: 0.21, height: 0.03, size: 0.016, gray: 0.82, centred: true)
    }

    func panel(x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat) {
        let panel = rect(x: x, top: top, width: width, height: height)
        context.setFillColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 1)
        context.fill(panel)
        context.setStrokeColor(red: 0.55, green: 0.47, blue: 0.3, alpha: 1)
        context.setLineWidth(max(1, h / 540))
        context.stroke(panel)
    }

    func text(_ string: String, x: CGFloat, top: CGFloat, width: CGFloat, height: CGFloat = 0.2, size: CGFloat, bold: Bool = false, gray: CGFloat = 0.9, centred: Bool = false) {
        let font = CTFontCreateUIFontForLanguage(bold ? .emphasizedSystem : .system, size * h, nil)!
        var alignment: CTTextAlignment = centred ? .center : .left
        let style = withUnsafeBytes(of: &alignment) { bytes in
            CTParagraphStyleCreate([CTParagraphStyleSetting(spec: .alignment, valueSize: MemoryLayout<CTTextAlignment>.size, value: bytes.baseAddress!)], 1)
        }
        let attributed = NSAttributedString(string: string, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: gray, alpha: 1),
            NSAttributedString.Key(kCTParagraphStyleAttributeName as String): style,
        ])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        let path = CGPath(rect: rect(x: x, top: top, width: width, height: height), transform: nil)
        CTFrameDraw(CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), path, nil), context)
    }

    func cards(_ names: [String], covered: Int? = nil, heading: Bool = true, offset: CGSize, compact: Bool = false) {
        // Align the four-card demo with the measured game columns. Keep the off-centre OCR stress fixture.
        let cardWidth: CGFloat = compact ? 0.164 : 0.2
        let cardHeight: CGFloat = 0.56
        let top = 0.24 + offset.height
        let centres = WexiSlots.Layout.of(count: compact ? 4 : 3).centres
        let spacing = centres[1] - centres[0]
        if heading {
            text(WexiSlots.headings[0], x: 0.2 + offset.width, top: (compact ? 0.185 : 0.15) + offset.height, width: 0.6, size: 0.034, bold: true, centred: true)
        }

        for (index, name) in names.enumerated() {
            let centre = 0.5 + (CGFloat(index) - CGFloat(names.count - 1) / 2) * spacing + offset.width
            let x = centre - cardWidth / 2
            panel(x: x, top: top, width: cardWidth, height: cardHeight)

            let icon = min(cardWidth * 0.3 * w, 0.1 * h)
            context.setFillColor(red: 0.2, green: 0.26, blue: 0.36, alpha: 1)
            context.fillEllipse(in: CGRect(x: centre * w - icon / 2, y: (1 - top - 0.012) * h - icon, width: icon, height: icon))

            let nameTop = top + 0.125
            text(name, x: x + cardWidth * 0.08, top: nameTop, width: cardWidth * 0.84, height: 0.14, size: 0.026, bold: true, gray: 0.94, centred: true)
            if index == covered {
                context.setFillColor(red: 0.16, green: 0.18, blue: 0.24, alpha: 1)
                context.fill(rect(x: x + cardWidth * 0.04, top: nameTop - 0.005, width: cardWidth * 0.92, height: 0.15))
            }

            context.setFillColor(gray: 0.45, alpha: 1)
            for line in 0..<4 {
                let lineWidth = cardWidth * (line == 3 ? 0.45 : 0.72)
                context.fill(rect(x: centre - lineWidth / 2, top: top + 0.33 + 0.04 * CGFloat(line), width: lineWidth, height: 0.008))
            }
        }
    }

    func shop(_ items: [String]) {
        panel(x: 0.12, top: 0.08, width: 0.76, height: 0.8)
        text("Item Shop", x: 0.14, top: 0.1, width: 0.3, size: 0.03, bold: true)
        text("1450", x: 0.78, top: 0.1, width: 0.08, size: 0.026, gray: 0.8)
        let columns = 5
        for (index, item) in items.prefix(30).enumerated() {
            let x = 0.14 + CGFloat(index % columns) * 0.145
            let top = 0.19 + CGFloat(index / columns) * 0.11
            context.setFillColor(red: 0.2, green: 0.26, blue: 0.36, alpha: 1)
            context.fill(rect(x: x, top: top, width: 0.03 * h / w, height: 0.03))
            text(item, x: x, top: top + 0.036, width: 0.135, height: 0.06, size: 0.017)
            text("\(800 + index * 150)", x: x + 0.04 * h / w, top: top + 0.004, width: 0.06, size: 0.016, gray: 0.75)
        }
    }

    func combat(ambiguousText: Bool = true) {
        text("12:34", x: 0.93, top: 0.01, width: 0.06, size: 0.02)
        text("3 / 1 / 5", x: 0.84, top: 0.01, width: 0.08, size: 0.02)
        text("FPS 144", x: 0.01, top: 0.01, width: 0.1, size: 0.016, gray: 0.7)
        text("21 ms", x: 0.01, top: 0.035, width: 0.1, size: 0.016, gray: 0.7)
        panel(x: 0.32, top: 0.86, width: 0.36, height: 0.13)
        for (index, key) in ["Q", "W", "E", "R", "D", "F"].enumerated() {
            text(key, x: 0.345 + CGFloat(index) * 0.05, top: 0.875, width: 0.03, size: 0.022, bold: true)
            text(index % 2 == 0 ? "\(4 + index)" : "", x: 0.345 + CGFloat(index) * 0.05, top: 0.905, width: 0.03, size: 0.02, gray: 0.7)
        }
        text("1250 / 2100", x: 0.44, top: 0.94, width: 0.14, size: 0.018, centred: true)
        text("640 / 980", x: 0.44, top: 0.962, width: 0.14, size: 0.016, gray: 0.7, centred: true)
        text("7", x: 0.325, top: 0.95, width: 0.02, size: 0.018)
        if ambiguousText {
            text("Power", x: 0.2, top: 0.3, width: 0.1, size: 0.02)
            text("Terror", x: 0.62, top: 0.52, width: 0.1, size: 0.02)
            text("Double kill", x: 0.42, top: 0.2, width: 0.2, size: 0.03, bold: true, centred: true)
        }
        for (index, damage) in ["128", "64", "311", "87"].enumerated() {
            text(damage, x: 0.4 + CGFloat(index) * 0.06, top: 0.4 + CGFloat(index % 2) * 0.05, width: 0.05, size: 0.022, bold: true)
        }
    }

    func scoreboard(sentenceAugment: String, stacked: [String]) {
        panel(x: 0.15, top: 0.12, width: 0.7, height: 0.5)
        let players = ["Paper Lantern", "Quiet Harbor", "Tin Whistle", "Moss Garden", "Blue Kettle"]
        for (index, player) in players.enumerated() {
            let top = 0.15 + CGFloat(index) * 0.085
            text(player, x: 0.18, top: top, width: 0.2, size: 0.022)
            text("\(index + 2) / \(5 - index) / \(index * 3)", x: 0.42, top: top, width: 0.12, size: 0.022)
            text("\(9 + index * 2)", x: 0.56, top: top, width: 0.05, size: 0.022)
        }
        for (index, name) in stacked.enumerated() {
            text(name, x: 0.64, top: 0.15 + CGFloat(index) * 0.045, width: 0.2, size: 0.022)
        }
        panel(x: 0.02, top: 0.7, width: 0.36, height: 0.2)
        text("Tin Whistle: nice fight", x: 0.03, top: 0.72, width: 0.34, size: 0.02)
        text("Moss Garden: I took \(sentenceAugment) again", x: 0.03, top: 0.76, width: 0.34, height: 0.03, size: 0.02)
        text("Blue Kettle: group mid", x: 0.03, top: 0.8, width: 0.34, size: 0.02)
    }
}

import AppKit
import MayhemCore

/// Button samples are hints only. Require exact, recent, independent reads both
/// before and after the down edge, then two clean departures after release.
struct ClickInference {
    struct Row {
        let ids: [String]
        let centres: [CGFloat]
        let place: WindowPlace
        let prints: [SlotPrint?]

        init?(_ reading: PickerReading, place: WindowPlace) {
            let cards = reading.cards
            guard reading.exactTriple, reading.headingVisible, (3...4).contains(cards.count),
                  reading.slots.count == cards.count, Set(cards.map(\.augmentID)).count == cards.count,
                  place.frame.width >= 960, place.frame.height >= 600 else { return nil }
            let xs = cards.map { $0.box.midX }
            let expected = OverlayMetrics.centres(count: cards.count, titles: xs)
            for (i, card) in cards.enumerated() {
                guard card.slot == i, abs(xs[i] - expected[i]) < 0.035,
                      (0.30...0.46).contains(card.box.midY) else { return nil }
            }
            self.ids = cards.map(\.augmentID)
            centres = expected
            self.place = place
            prints = reading.prints
        }

        func hit(_ point: CGPoint) -> String? {
            let frame = place.frame
            let x = (point.x - frame.minX) / frame.width
            let y = (frame.maxY - point.y) / frame.height
            guard (0.34...0.63).contains(y),
                  let index = centres.firstIndex(where: { abs($0 - x) < 0.06 }) else { return nil }
            return ids[index]
        }
    }

    private struct Press {
        var id: String
        var origin: CGPoint
        var down: TimeInterval
        var up: TimeInterval?
        var witnessed = false
        var lastHeld: TimeInterval?
        var presented: TimeInterval?
    }

    private var press: Press?
    private var row: Row?
    private var lastFrame: TimeInterval = 0
    private var lastSample: TimeInterval?
    private var neutral = false
    private var stable = false
    private var firstExit: TimeInterval?

    var target: WindowPlace? { stable && firstExit == nil ? row?.place : nil }
    var needsPoint: Bool { press != nil && press?.up == nil }
    var needsWitness: Bool { press?.witnessed == false && press?.presented == nil }
    var slotCount: Int { row?.ids.count ?? 0 }
    static let sampleMilliseconds = 10

    /// A fresh crop must match every OCR slot. Its presentation timestamp must
    /// also fall inside the observed hold, checked at exit even for late delivery.
    mutating func witness(_ sample: TitleCamera.Sample, place: WindowPlace) {
        guard let row, let p = press, place == row.place, sample.presented > p.down,
              sample.presented - p.down < 0.15,
              row.prints.count == row.ids.count, sample.prints.count == row.ids.count,
              zip(row.prints, sample.prints).allSatisfy({ old, new in
                  guard let old, let new else { return false }
                  return new.hasContrast && !old.differs(from: new)
              }) else { self = Self(); return }
        press?.presented = sample.presented
    }
    var isReleased: Bool { press?.up != nil }

    mutating func see(_ next: Row, started: TimeInterval, now: TimeInterval) {
        guard now - started <= 0.45, started > lastFrame else { self = Self(); return }
        if let row, row.ids == next.ids, row.place == next.place, row.centres == next.centres,
           started - lastFrame <= 0.65, firstExit == nil {
            stable = true
            if let p = press, started >= p.down {
                // A persisting picker after a completed click is not a selection.
                guard started - p.down < 0.36, p.up.map({ started <= $0 }) ?? true else {
                    self = Self()
                    return
                }
                press?.witnessed = true
            }
        } else {
            self = Self()
        }
        row = next
        lastFrame = started
    }

    func fresh(at time: TimeInterval) -> Bool {
        target != nil && time - lastFrame <= 0.50 && (lastSample.map { time - $0 <= 0.075 } ?? true)
    }

    /// True requests a corroborating capture. Store a point only during a press.
    mutating func sample(buttons: Int, point: CGPoint?, at time: TimeInterval) -> Bool {
        guard fresh(at: time), let row, buttons == 0 || buttons == 1 else { self = Self(); return false }
        lastSample = time
        if var p = press {
            if let up = p.up {
                if buttons != 0 || time - up > 0.65 { self = Self() }
                return false
            }
            guard time - p.down < 0.36, let point, row.hit(point) == p.id,
                  hypot(point.x - p.origin.x, point.y - p.origin.y) <= 8 else { self = Self(); return false }
            if buttons == 0 {
                guard p.lastHeld != nil else { self = Self(); return false }
                p.up = time
                p.origin = .zero
            } else {
                p.lastHeld = time
            }
            press = p
            return false
        }
        if buttons == 0 { neutral = true; return false }
        guard neutral, let point, let id = row.hit(point) else { self = Self(); return false }
        press = Press(id: id, origin: point, down: time)
        return true
    }

    func changedTitles(in image: CGImage) -> Bool {
        guard let row, row.prints.count == row.ids.count else { return false }
        let current = SlotPrint.prints(of: image, count: row.ids.count)
        return zip(row.prints, current).allSatisfy { old, new in
            guard let old, let new else { return false }
            return new.hasContrast && old.differs(from: new)
        }
    }

    mutating func exit(place: WindowPlace, started: TimeInterval, now: TimeInterval, closed: Bool) -> String? {
        guard let p = press, let up = p.up, let held = p.lastHeld,
              (p.witnessed && up - p.down >= 0.035) || (p.presented.map { $0 <= held } ?? false),
              row?.place == place,
              started > up, now - started <= 0.45, now - up < 1.25 else { self = Self(); return nil }
        if let firstExit {
            self = Self()
            return closed && started > firstExit && started - firstExit <= 0.65 ? p.id : nil
        }
        guard !closed, started - up < 0.55 else { self = Self(); return nil }
        firstExit = started
        return nil
    }
}

extension LiveGameSource {
    /// Validate the actual front PID and window bounds in one front-to-back pass.
    /// Ignore only Mayhem's own non-interactive panel. No window titles are read.
    func permitsSample(_ target: WindowPlace, overlay: OverlayPanel?) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.bundleIdentifier?.lowercased() == GameApp.gameBundleID,
              let height = NSScreen.screens.first?.frame.height,
              NSScreen.screens.filter({ $0.frame.contains(target.frame) }).count == 1,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
        else { return false }
        let ignored = overlay?.ignoresMouseEvents == true ? overlay?.windowNumber : nil
        return Self.uncovered(target, pid: Int(front.processIdentifier), primaryHeight: height,
                              overlayID: ignored, windows: windows)
    }

    static func uncovered(_ target: WindowPlace, pid: Int, primaryHeight height: CGFloat,
                          overlayID: Int?, windows: [[String: Any]]) -> Bool {
        let picker = target.frame.insetBy(dx: target.frame.width * 0.12, dy: target.frame.height * 0.14)
        for window in windows {
            guard let id = window[kCGWindowNumber as String] as? Int,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: bounds) else { return false }
            let frame = ScreenGeometry.appKitFrame(fromTopLeft: rect, primaryScreenHeight: height)
            if id == Int(target.windowID) {
                return window[kCGWindowOwnerPID as String] as? Int == pid
                    && frame == target.frame && window[kCGWindowLayer as String] as? Int == target.layer
            }
            if id == overlayID { continue }
            if frame.intersects(picker) { return false }
        }
        return false
    }
}

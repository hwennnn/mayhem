import CoreGraphics
import Foundation
import MayhemCore

/// Every layout number of the overlay, in points, on an 8-point grid. Tune here after a real game.
struct OverlayMetrics: Equatable {
    /// Where the three card titles sit across the game window, as fractions of its width.
    var slotCentres: [CGFloat] = WexiSlots.centres
    /// The cards begin about here; the build column never reaches it.
    var cardsStart: CGFloat = 0.16

    /// The note band is docked to the top edge and never taller than this share of the window,
    /// so it stays clear of the picker's heading and cards.
    var bandHeightFraction: CGFloat = 0.11
    var bandMaxHeight: CGFloat = 96
    var columnTextMaxWidth: CGFloat = 400
    var columnPadding: CGFloat = 8
    var bandPadding: CGFloat = 6

    var buildWidthFraction: CGFloat = 0.14
    var buildMaxWidth: CGFloat = 192
    var buildPadding: CGFloat = 8
    var portraitSize: CGFloat = 28
    var iconSize: CGFloat = 24
    var iconGap: CGFloat = 4
    var iconCorner: CGFloat = 2

    var edgeInset: CGFloat = 8
    var cornerRadius: CGFloat = 6
    /// Dark enough to read white text over a white backdrop as well as a dark one.
    var backingOpacity: Double = 0.86
    var hairlineOpacity: Double = 0.14

    // One type scale: three sizes, two weights (regular and semibold).
    var leadSize: CGFloat = 12
    var bodySize: CGFloat = 11
    var captionSize: CGFloat = 10
    var primaryOpacity: Double = 1
    var secondaryOpacity: Double = 0.82
    var mutedOpacity: Double = 0.58

    static let standard = OverlayMetrics()
}

/// The slim band of notes across the top of the game window: three equal columns, each centred on a card slot.
struct BandLayout: Equatable {
    let frame: CGRect
    let columnWidth: CGFloat
    /// Left edge of each column, so that its middle is the slot centre.
    let columnMinXs: [CGFloat]

    static func make(window: CGSize, metrics: OverlayMetrics = .standard) -> BandLayout {
        let centres = metrics.slotCentres
        var spacing: CGFloat = 0.24
        if centres.count > 1 {
            spacing = centres[1] - centres[0]
            for index in 1..<centres.count {
                spacing = min(spacing, centres[index] - centres[index - 1])
            }
        }
        let columnWidth: CGFloat = (spacing * window.width).rounded(.down)
        var minXs: [CGFloat] = []
        for centre in centres {
            let left: CGFloat = (centre * window.width - columnWidth / 2).rounded()
            minXs.append(max(0, left))
        }
        let minX: CGFloat = minXs.first ?? 0
        let lastX: CGFloat = minXs.last ?? 0
        let maxX: CGFloat = min(window.width, lastX + columnWidth)
        let share: CGFloat = (window.height * metrics.bandHeightFraction).rounded(.down)
        let height: CGFloat = min(share, metrics.bandMaxHeight)
        return BandLayout(
            frame: CGRect(x: minX, y: 0, width: maxX - minX, height: height),
            columnWidth: columnWidth, columnMinXs: minXs
        )
    }
}

/// The build column on the left edge: narrow, vertically centred, and always left of the cards.
struct BuildColumnLayout: Equatable {
    let frame: CGRect

    static func make(window: CGSize, metrics: OverlayMetrics = .standard) -> BuildColumnLayout {
        let band = BandLayout.make(window: window, metrics: metrics)
        let limit: CGFloat = window.width * metrics.cardsStart - 2 * metrics.edgeInset
        let share: CGFloat = window.width * metrics.buildWidthFraction
        let fitting: CGFloat = min(share, limit, metrics.buildMaxWidth)
        let width: CGFloat = max(0, fitting).rounded(.down)
        let top: CGFloat = band.frame.maxY + metrics.edgeInset
        return BuildColumnLayout(frame: CGRect(
            x: metrics.edgeInset, y: top, width: width, height: max(0, window.height - top - metrics.edgeInset)
        ))
    }

    /// How many item icons fit on one row.
    static func iconsPerRow(width: CGFloat, metrics: OverlayMetrics = .standard) -> Int {
        let inner: CGFloat = width - 2 * metrics.buildPadding
        let step: CGFloat = metrics.iconSize + metrics.iconGap
        let count: Int = Int((inner + metrics.iconGap) / step)
        return max(0, count)
    }
}

/// Cards are placed by slot (left, middle, right), not by the text boxes the reader reports,
/// so the notes do not jitter from one reading to the next.
enum SlotLayout {
    /// The slot a read card belongs to. Core says which; cards without a usable slot fall back to the nearest centre.
    static func slot(for card: ReadCard, metrics: OverlayMetrics = .standard) -> Int {
        if metrics.slotCentres.indices.contains(card.slot) { return card.slot }
        var nearest = 0
        var distance = CGFloat.infinity
        for (index, centre) in metrics.slotCentres.enumerated() where abs(centre - card.box.midX) < distance {
            nearest = index
            distance = abs(centre - card.box.midX)
        }
        return nearest
    }

    /// Cards by slot. When two cards claim one slot the first keeps it.
    static func assign(_ cards: [ReadCard], metrics: OverlayMetrics = .standard) -> [ReadCard?] {
        var slots = [ReadCard?](repeating: nil, count: metrics.slotCentres.count)
        for card in cards {
            let index = slot(for: card, metrics: metrics)
            if slots[index] == nil {
                slots[index] = card
            }
        }
        return slots
    }
}

enum ScreenGeometry {
    /// Window frames from the window server have a top-left origin on the primary display;
    /// AppKit windows are placed from the bottom-left of the same display.
    static func appKitFrame(fromTopLeft frame: CGRect, primaryScreenHeight: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: primaryScreenHeight - frame.maxY, width: frame.width, height: frame.height)
    }

    /// Scale for a capture whose long edge is about `longEdge` pixels, never above 2x.
    static func captureScale(window: CGSize, longEdge: CGFloat = 2048) -> CGFloat {
        min(longEdge / max(window.width, window.height, 1), 2)
    }

    static func captureSize(window: CGSize, longEdge: CGFloat = 2048) -> (width: Int, height: Int) {
        let scale = captureScale(window: window, longEdge: longEdge)
        return (max(1, Int((window.width * scale).rounded())), max(1, Int((window.height * scale).rounded())))
    }
}

/// Everything the overlay draws. The panel re-renders only when this value changes.
struct OverlayContent: Equatable {
    struct Card: Equatable {
        let augmentID: String
        let title: String
        let effect: String?
        /// "Synergy", "Tradeoff" or "Conflict": a plain label, drawn the same for every kind.
        let fitLabel: String?
        let fit: String?
    }

    struct Champion: Equatable {
        let id: String?
        let name: String
        let role: String?
    }

    struct Item: Equatable {
        let id: Int?
        let name: String
    }

    struct Build: Equatable {
        let name: String
        let reason: String
        let items: [Item]
    }

    let frame: CGRect
    let windowLayer: Int
    /// One entry per slot, left to right; nil where no card was read.
    let slots: [Card?]
    let champion: Champion?
    let builds: [Build]
    let simulation: Bool

    var unreadSlots: Int { slots.filter { $0 == nil }.count }

    static func make(state: AppState, store: ContentStore, metrics: OverlayMetrics = .standard) -> OverlayContent? {
        guard !state.overlayHidden, state.gameFront, state.phase == .picker,
              let frame = state.windowFrame, let offer = state.offer, let notes = state.notes
        else { return nil }

        let slots = SlotLayout.assign(offer.cards, metrics: metrics).map { read -> Card? in
            guard let read, let note = notes.cards.first(where: { $0.augmentID == read.augmentID }) else { return nil }
            return card(note)
        }
        guard slots.contains(where: { $0 != nil }) else { return nil }
        return OverlayContent(
            frame: frame,
            windowLayer: state.windowLayer,
            slots: slots,
            champion: champion(named: AppState.champion(of: state.snapshot), store: store),
            builds: notes.builds.prefix(NoteEngine.maxBuilds).map { build($0, store: store) },
            simulation: state.simulation
        )
    }

    static func card(_ note: CardNote) -> Card {
        let fit = note.effect == nil ? nil : note.fit.first
        return Card(
            augmentID: note.augmentID, title: note.title, effect: note.effect,
            fitLabel: fit == nil ? nil : note.kind.map(label), fit: fit
        )
    }

    static func label(_ kind: NoteKind) -> String {
        switch kind {
        case .synergy: return "Synergy"
        case .tradeoff: return "Tradeoff"
        case .conflict: return "Conflict"
        }
    }

    static func champion(named name: String?, store: ContentStore) -> Champion? {
        guard let name else { return nil }
        guard let profile = store.champion(named: name) else { return Champion(id: nil, name: name, role: nil) }
        return Champion(id: profile.id, name: profile.name, role: ChampionRole.text(for: profile))
    }

    static func build(_ build: BuildPath, store: ContentStore) -> Build {
        Build(
            name: build.name, reason: build.reason ?? build.when,
            items: build.items.prefix(BuildPath.shownItems).map { Item(id: store.itemID(named: $0), name: $0) }
        )
    }
}

/// A two to four word description of how a champion plays, from its profile.
enum ChampionRole {
    static func text(for profile: ChampionProfile) -> String? {
        guard profile.hasProfile, let range = profile.range, let damage = profile.damage else { return nil }
        let style: [(Trait, String)] = [
            (.tank, "tank"), (.healer, "healer"), (.shielder, "shielder"), (.burst, "burst"), (.poke, "poke"),
            (.onHit, "on-hit"), (.crit, "crit"), (.autoAttacker, "attacker"), (.sustainedDamage, "fighter"), (.crowdControl, "control"),
        ]
        let styleWord: String? = style.first { profile.traits.contains($0.0) }?.1
        let words: [String?] = [range.rawValue.capitalized, damage.rawValue, styleWord]
        return words.compactMap { $0 }.joined(separator: " ")
    }
}

/// Short letters for an icon that has not loaded: "LE" for Luden's Echo.
enum IconPlaceholder {
    static func letters(for name: String) -> String {
        let pieces: [Substring] = name.split { !$0.isLetter && !$0.isNumber && $0 != "'" }
        let words: [Substring] = pieces.filter { $0.first?.isLetter == true || $0.first?.isNumber == true }
        guard let first = words.first else { return "" }
        if words.count == 1 { return String(first.prefix(2)).uppercased() }
        let initials: [String] = words.prefix(2).compactMap { $0.first }.map { String($0).uppercased() }
        return initials.joined()
    }
}

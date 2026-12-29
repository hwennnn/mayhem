import AppKit
import CoreGraphics
import CoreText
import Foundation
import MayhemCore

/// Every layout number of the overlay, in points, on an 8-point grid. Tune here after a real game.
struct OverlayMetrics: Equatable {
    /// Where the card titles sit across the game window, as fractions of its width.
    var slotCentres: [CGFloat] = WexiSlots.centres
    /// The cards begin about here; the build column never reaches it.
    var cardsStart: CGFloat = 0.16

    /// A badge sits just above its card: its bottom edge is at this share of the window's height.
    /// Three cards: the picker's heading starts at 15%. Four cards (measured in a real game): the cards start at 17.8%.
    var badgeBottomFraction: CGFloat = 0.145
    /// A badge is this share of the distance between two cards wide, which is about one card.
    var badgeWidthShare: CGFloat = 0.86
    var badgeMaxWidth: CGFloat = 300
    var badgePadding: CGFloat = 8
    /// The square that holds the letter.
    var gradeSize: CGFloat = 40
    /// The diamond on the best card's badge, and the width of every frame line.
    var diamondSize: CGFloat = 8
    var edgeWidth: CGFloat = 1
    var gradeGap: CGFloat = 8
    var lineGap: CGFloat = 2
    var noteMaxLines = 3

    /// The build column starts below this share of the height, clear of the badges.
    var buildTopFraction: CGFloat = 0.18
    var buildWidthFraction: CGFloat = 0.14
    var buildMaxWidth: CGFloat = 192
    var buildPadding: CGFloat = 8
    var portraitSize: CGFloat = 28
    var iconSize: CGFloat = 24
    var iconGap: CGFloat = 4
    var iconCorner: CGFloat = 2

    var edgeInset: CGFloat = 8
    var cornerRadius: CGFloat = 6
    /// Dark enough to read light text over a white backdrop as well as a dark one.
    var backingOpacity: Double = 0.94

    // One type scale: three sizes, two weights (regular and semibold). The letter is the one exception.
    var leadSize: CGFloat = 13
    var bodySize: CGFloat = 11
    var captionSize: CGFloat = 10
    var gradeLetterSize: CGFloat = 34
    var primaryOpacity: Double = 1
    var secondaryOpacity: Double = 0.82
    var mutedOpacity: Double = 0.58

    static let standard = OverlayMetrics()

    /// Windows up to this tall use the standard sizes; taller ones scale them up, to at most `largestScale`.
    static let referenceHeight: CGFloat = 800
    static let largestScale: CGFloat = 1.5

    /// How much larger everything is drawn in a window of this size. The game draws its own interface
    /// larger in a larger window, and fixed 10 to 12 point text is too small to glance at there.
    static func scale(for window: CGSize) -> CGFloat {
        let raw: CGFloat = window.height / referenceHeight
        let stepped: CGFloat = (raw * 20).rounded(.down) / 20
        return min(max(stepped, 1), largestScale)
    }

    /// The standard sizes scaled for a window. Every length grows by the same factor, so the layout in a
    /// large window is the layout of a smaller one, enlarged: nothing wraps or clips differently.
    static func fitted(to window: CGSize) -> OverlayMetrics {
        standard.scaled(by: scale(for: window))
    }

    /// Where three cards sit in the real game, measured from a real offer: the same spacing as four.
    /// The reading rules' own three columns are wider apart, as the practice picker draws them.
    static let realThree: [CGFloat] = [0.308, 0.5, 0.692]

    /// The column centres that lie nearest the titles that were read.
    static func centres(count: Int, titles: [CGFloat]) -> [CGFloat] {
        let standard: [CGFloat] = WexiSlots.Layout.of(count: count).centres
        guard count == 3, !titles.isEmpty else { return standard }
        func miss(_ centres: [CGFloat]) -> CGFloat {
            titles.reduce(0) { sum, x in sum + (centres.map { abs($0 - x) }.min() ?? 0) }
        }
        // Clearly nearer, not merely nearer: a title read a little off centre must not move every badge.
        return miss(realThree) * 2 < miss(standard) ? realThree : standard
    }

    /// The same sizes with the columns at `centres`.
    func columns(at centres: [CGFloat]) -> OverlayMetrics {
        var next = columns(centres.count)
        next.slotCentres = centres
        if centres == Self.realThree {
            next.badgeBottomFraction = 0.176
        }
        return next
    }

    /// The same sizes with a column for each of `count` cards.
    func columns(_ count: Int) -> OverlayMetrics {
        var next = self
        next.slotCentres = WexiSlots.Layout.of(count: count).centres
        if count >= 4 {
            // Measured in a real four-card offer: the first card starts at 12.9% and the cards at 17.8% down.
            next.cardsStart = 0.125
            next.badgeBottomFraction = 0.176
        }
        return next
    }

    func scaled(by factor: CGFloat) -> OverlayMetrics {
        guard factor != 1 else { return self }
        var next = self
        next.badgeMaxWidth = (badgeMaxWidth * factor).rounded()
        next.badgePadding = (badgePadding * factor).rounded()
        next.gradeSize = (gradeSize * factor).rounded()
        next.gradeGap = (gradeGap * factor).rounded()
        next.diamondSize = (diamondSize * factor).rounded()
        next.edgeWidth = max(1, (edgeWidth * factor).rounded(.down))
        next.lineGap = (lineGap * factor).rounded()
        next.buildMaxWidth = (buildMaxWidth * factor).rounded()
        next.buildPadding = (buildPadding * factor).rounded()
        next.portraitSize = (portraitSize * factor).rounded()
        next.iconSize = (iconSize * factor).rounded()
        next.iconGap = (iconGap * factor).rounded()
        next.iconCorner = (iconCorner * factor).rounded()
        next.edgeInset = (edgeInset * factor).rounded()
        next.cornerRadius = (cornerRadius * factor).rounded()
        next.leadSize = leadSize * factor
        next.bodySize = bodySize * factor
        next.captionSize = captionSize * factor
        next.gradeLetterSize = gradeLetterSize * factor
        return next
    }
}

/// One badge above each card: equal widths, each centred on its card, bottoms on one line.
struct BadgeLayout: Equatable {
    /// One frame per slot, left to right, in the window's top-left coordinates.
    let frames: [CGRect]

    var width: CGFloat { frames.first?.width ?? 0 }

    static func width(window: CGSize, metrics: OverlayMetrics = .standard) -> CGFloat {
        let centres = metrics.slotCentres
        var spacing: CGFloat = 0.24
        if centres.count > 1 {
            spacing = centres[1] - centres[0]
            for index in 1..<centres.count {
                spacing = min(spacing, centres[index] - centres[index - 1])
            }
        }
        return min((spacing * metrics.badgeWidthShare * window.width).rounded(.down), metrics.badgeMaxWidth)
    }

    /// Width a badge leaves for its text, beside the letter.
    static func textWidth(badgeWidth: CGFloat, metrics: OverlayMetrics = .standard) -> CGFloat {
        badgeWidth - 2 * metrics.badgePadding - metrics.gradeSize - metrics.gradeGap
    }

    /// `height` is what the tallest badge needs; every badge takes it, so the row is level.
    static func make(window: CGSize, height: CGFloat, metrics: OverlayMetrics = .standard) -> BadgeLayout {
        let width: CGFloat = width(window: window, metrics: metrics)
        let bottom: CGFloat = (window.height * metrics.badgeBottomFraction).rounded(.down)
        let tall: CGFloat = min(height.rounded(.up), max(0, bottom - metrics.edgeInset))
        var frames: [CGRect] = []
        for centre in metrics.slotCentres {
            let left: CGFloat = (centre * window.width - width / 2).rounded()
            frames.append(CGRect(x: min(max(0, left), max(0, window.width - width)), y: bottom - tall, width: width, height: tall))
        }
        return BadgeLayout(frames: frames)
    }
}

/// How tall one badge is. Measured with Core Text, so it can be tested without a screen.
struct BadgePlan: Equatable {
    let noteLines: Int
    let height: CGFloat
    /// True when the note is longer than the lines a badge allows; it then ends in an ellipsis.
    let truncated: Bool

    static func make(_ card: OverlayContent.Card?, textWidth: CGFloat, metrics: OverlayMetrics = .standard) -> BadgePlan {
        var text: CGFloat = NotePlan.lineHeight(metrics.leadSize)
        var noteLines = 0
        var truncated = false
        if let note = card?.fit {
            let needed: Int = NotePlan.lines(
                NotePlan.fitText(label: card?.fitLabel, note: note, size: metrics.captionSize, metrics: metrics),
                width: textWidth - NotePlan.safety
            )
            noteLines = min(needed, metrics.noteMaxLines)
            truncated = needed > metrics.noteMaxLines
            text += metrics.lineGap + CGFloat(noteLines) * NotePlan.lineHeight(metrics.captionSize)
        }
        return BadgePlan(noteLines: noteLines, height: 2 * metrics.badgePadding + max(metrics.gradeSize, text), truncated: truncated)
    }
}

/// The build column on the left edge: narrow, vertically centred, and always left of the cards.
struct BuildColumnLayout: Equatable {
    let frame: CGRect

    static func make(window: CGSize, metrics: OverlayMetrics = .standard) -> BuildColumnLayout {
        let limit: CGFloat = window.width * metrics.cardsStart - 2 * metrics.edgeInset
        let share: CGFloat = window.width * metrics.buildWidthFraction
        let fitting: CGFloat = min(share, limit, metrics.buildMaxWidth)
        let width: CGFloat = max(0, fitting).rounded(.down)
        // Below the badges, so the column never touches them.
        let top: CGFloat = (window.height * metrics.buildTopFraction).rounded(.down) + metrics.edgeInset
        return BuildColumnLayout(frame: CGRect(
            x: metrics.edgeInset, y: top, width: width, height: max(0, window.height - top - metrics.edgeInset)
        ))
    }

    /// Beside the item shop, which real games showed starting 37% across: the column's right edge stops short of it.
    static func beside(shop window: CGSize, metrics: OverlayMetrics = .standard) -> BuildColumnLayout {
        let width: CGFloat = min(window.width * metrics.buildWidthFraction, metrics.buildMaxWidth).rounded(.down)
        let right: CGFloat = (window.width * 0.365).rounded(.down)
        let top: CGFloat = (window.height * metrics.buildTopFraction).rounded(.down)
        return BuildColumnLayout(frame: CGRect(x: max(metrics.edgeInset, right - width), y: top, width: width, height: max(0, window.height * 0.6 - top)))
    }

    /// Lines the role under the champion's name and a build's "name  reason" line may take, so neither is cut off.
    static let roleMaxLines = 3
    static let reasonMaxLines = 4

    /// Width left for the role beside the portrait.
    static func roleWidth(column: CGFloat, metrics: OverlayMetrics = .standard) -> CGFloat {
        column - 2 * metrics.buildPadding - metrics.portraitSize - 8
    }

    static func roleLines(_ role: String, column: CGFloat, metrics: OverlayMetrics = .standard) -> Int {
        let text = NSAttributedString(string: role, attributes: [.font: NSFont.systemFont(ofSize: metrics.captionSize)])
        return NotePlan.lines(text, width: roleWidth(column: column, metrics: metrics) - NotePlan.safety)
    }

    static func reasonLines(_ build: OverlayContent.Build, column: CGFloat, metrics: OverlayMetrics = .standard) -> Int {
        let text = NSMutableAttributedString(
            string: build.name, attributes: [.font: NSFont.systemFont(ofSize: metrics.bodySize, weight: .semibold)]
        )
        text.append(NSAttributedString(string: "  " + build.reason, attributes: [.font: NSFont.systemFont(ofSize: metrics.captionSize)]))
        return NotePlan.lines(text, width: column - 2 * metrics.buildPadding - NotePlan.safety)
    }

    /// How many item icons fit on one row.
    static func iconsPerRow(width: CGFloat, metrics: OverlayMetrics = .standard) -> Int {
        let inner: CGFloat = width - 2 * metrics.buildPadding
        let step: CGFloat = metrics.iconSize + metrics.iconGap
        let count: Int = Int((inner + metrics.iconGap) / step)
        return max(0, count)
    }
}

/// Text measuring shared by the badges and the build column.
enum NotePlan {
    /// Narrower than the real column by this much, so a small difference in line breaking cannot cut a word.
    static let safety: CGFloat = 4

    static func lineHeight(_ size: CGFloat) -> CGFloat {
        (size * 1.3).rounded(.up)
    }

    static func lines(_ text: NSAttributedString, width: CGFloat) -> Int {
        let setter = CTFramesetterCreateWithAttributedString(text)
        let path = CGPath(rect: CGRect(x: 0, y: 0, width: max(1, width), height: 10_000), transform: nil)
        let frame = CTFramesetterCreateFrame(setter, CFRange(location: 0, length: 0), path, nil)
        return (CTFrameGetLines(frame) as? [CTLine])?.count ?? 0
    }

    static func fitText(label: String?, note: String, size: CGFloat, metrics: OverlayMetrics) -> NSAttributedString {
        let text = NSMutableAttributedString()
        if let label {
            let font = NSFont.systemFont(ofSize: metrics.captionSize, weight: .semibold)
            text.append(NSAttributedString(string: label + "  ", attributes: [.font: font]))
        }
        text.append(NSAttributedString(string: note, attributes: [.font: NSFont.systemFont(ofSize: size)]))
        return text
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
        /// How the augment has done on this champion. Nil when there is no data for the pair.
        var grade: AugmentGrade?
        /// The grade in words: "Strong on Jarvan IV".
        var verdict: String?
        /// The highest placed card of this offer.
        var best = false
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
    /// Where each slot's card sits across the window. Nil uses the standard columns for the slot count.
    var centres: [CGFloat]?
    let champion: Champion?
    let builds: [Build]
    let simulation: Bool
    /// Shown for the item shop, not for a pick: no badges, and the build column stands beside the shop.
    var shop = false

    var unreadSlots: Int { slots.filter { $0 == nil }.count }

    static func make(state: AppState, store: ContentStore, metrics: OverlayMetrics = .standard) -> OverlayContent? {
        guard !state.overlayHidden, state.gameFront, let frame = state.windowFrame else { return nil }
        guard state.phase == .picker, let offer = state.offer, let notes = state.notes else {
            return shop(state: state, store: store, frame: frame)
        }

        var metrics = metrics
        metrics.slotCentres = WexiSlots.Layout.of(count: offer.slotCount).centres
        let champion = champion(named: store.championName(of: state.snapshot), store: store)
        var slots = SlotLayout.assign(offer.cards, metrics: metrics).map { read -> Card? in
            guard let read, let note = notes.cards.first(where: { $0.augmentID == read.augmentID }) else { return nil }
            var shown = card(note)
            // The champion's own letter; failing that, the augment's letter across every champion, said as such.
            if let own = state.grades[read.augmentID] {
                shown.grade = own.grade
                shown.verdict = verdict(own.grade, champion: champion?.name)
            } else if let overall = state.overallGrades[read.augmentID] {
                shown.grade = overall.grade
                shown.verdict = verdict(overall.grade, champion: nil) + " overall"
            }
            return shown
        }
        guard slots.contains(where: { $0 != nil }) else { return nil }
        // Positions break ties only within one population. An unread or unrated card
        // can outrank every visible letter, and a pending champion response can reverse them.
        let ratings = slots.map { card in
            card.flatMap { state.grades[$0.augmentID] ?? state.overallGrades[$0.augmentID] }
        }
        if !state.gradesPending, champion?.id != nil, let winner = best(of: ratings) {
            let tied = slots.compactMap { $0 }.filter { $0.grade == ratings[winner]?.grade }
            let own = tied.filter { state.grades[$0.augmentID] != nil }
            if own.isEmpty || own.count == tied.count { slots[winner]?.best = true }
        }
        return OverlayContent(
            frame: frame,
            windowLayer: state.windowLayer,
            slots: slots,
            centres: OverlayMetrics.centres(count: offer.slotCount, titles: offer.cards.map(\.box.midX)),
            champion: champion,
            builds: builds(notes: notes, state: state).map { build($0, store: store) },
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

    /// The overlay while the item shop is open: what to buy next, beside the shop, and nothing else.
    static func shop(state: AppState, store: ContentStore, frame: CGRect) -> OverlayContent? {
        guard state.shopOpen, state.phase == .inGame, let snapshot = state.snapshot,
              let champion = champion(named: store.championName(of: snapshot), store: store)
        else { return nil }
        var paths = ItemPath.next(state.itemPaths, owned: snapshot.items, limit: NoteEngine.maxBuilds)
        if paths.isEmpty {
            paths = NoteEngine(store: store).notes(champion: champion.name, augmentIDs: [], ownedItems: snapshot.items).builds
        }
        guard !paths.isEmpty else { return nil }
        return OverlayContent(
            frame: frame, windowLayer: state.windowLayer, slots: [], champion: champion,
            builds: paths.prefix(NoteEngine.maxBuilds).map { build($0, store: store) },
            simulation: state.simulation, shop: true
        )
    }

    /// What players build on this champion, following the items already owned; the written notes until that is known.
    static func builds(notes: OfferNotes, state: AppState) -> [BuildPath] {
        let next = ItemPath.next(state.itemPaths, owned: state.snapshot?.items ?? [], limit: NoteEngine.maxBuilds)
        return next.isEmpty ? Array(notes.builds.prefix(NoteEngine.maxBuilds)) : next
    }

    /// The slot that stands highest among this champion's augments. Only a complete offer supports a winner.
    static func best(of ratings: [AugmentRating?]) -> Int? {
        let rated: [(slot: Int, rating: AugmentRating)] = ratings.enumerated().compactMap { slot, rating in rating.map { (slot, $0) } }
        guard rated.count >= 2, rated.count == ratings.count else { return nil }
        // The letter decides; the position only separates two cards with the same letter.
        return rated.min { a, b in
            if a.rating.grade != b.rating.grade { return a.rating.grade > b.rating.grade }
            return a.rating.order != b.rating.order ? a.rating.order < b.rating.order : a.slot < b.slot
        }?.slot
    }

    static func verdict(_ grade: AugmentGrade, champion: String?) -> String {
        let word: String
        switch grade {
        case .s: word = "Great"
        case .a: word = "Strong"
        case .b: word = "Fine"
        case .c: word = "Weak"
        case .d: word = "Poor"
        }
        return champion.map { "\(word) on \($0)" } ?? word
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
        if let role = profile.role, !role.isEmpty { return role }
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

import MayhemCore
import SwiftUI

/// The in-game overlay: a badge above each card with its letter, and a narrow build column on the left.
struct OverlayView: View {
    let content: OverlayContent
    @ObservedObject var icons: IconCache
    /// Fixed sizes, for tests. Nil sizes everything for the window it is drawn in.
    var fixedMetrics: OverlayMetrics?

    var body: some View {
        GeometryReader { proxy in
            let sized = fixedMetrics ?? OverlayMetrics.fitted(to: proxy.size)
            let metrics = content.slots.isEmpty ? sized : (content.centres.map { sized.columns(at: $0) } ?? sized.columns(content.slots.count))
            let textWidth = BadgeLayout.textWidth(badgeWidth: BadgeLayout.width(window: proxy.size, metrics: metrics), metrics: metrics)
            let plans = content.slots.map { BadgePlan.make($0, textWidth: textWidth, metrics: metrics) }
            let badges = BadgeLayout.make(window: proxy.size, height: plans.map(\.height).max() ?? 0, metrics: metrics)
            let builds = content.shop ? BuildColumnLayout.beside(shop: proxy.size, metrics: metrics) : BuildColumnLayout.make(window: proxy.size, metrics: metrics)
            ZStack(alignment: .topLeading) {
                ForEach(Array(content.slots.enumerated()), id: \.offset) { index, card in
                    let frame = badges.frames[index]
                    Badge(card: card, plan: plans[index], metrics: metrics)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                }

                if let champion = content.champion {
                    BuildColumn(champion: champion, builds: content.builds, credit: content.slots.contains { $0?.grade != nil }, icons: icons, metrics: metrics)
                        .frame(width: builds.frame.width)
                        .frame(height: builds.frame.height, alignment: content.shop ? .topLeading : .leading)
                        .offset(x: builds.frame.minX, y: builds.frame.minY)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
    }
}

/// The overlay's colours, taken from the game's own augment cards: their dark teal face, steel frame and gold trim.
enum Palette {
    static let face = Color(red: 0.020, green: 0.078, blue: 0.102)
    static let steel = Color(red: 0.69, green: 0.73, blue: 0.75)
    static let gold = Color(red: 0.86, green: 0.71, blue: 0.40)
    static let cream = Color(red: 0.94, green: 0.91, blue: 0.84)
    static let slate = Color(red: 0.52, green: 0.58, blue: 0.61)
    static let ember = Color(red: 0.80, green: 0.36, blue: 0.27)
    static let brightGold = Color(red: 0.98, green: 0.84, blue: 0.47)
    /// The game's own keyword colours.
    static let heal = Color(red: 0.36, green: 0.80, blue: 0.52)
}

/// The panel everything on the overlay is drawn on: the card's face with a thin steel edge.
/// `tab` squares the bottom corners, so a badge reads as a tab on the card below it.
struct Plate: View {
    let metrics: OverlayMetrics
    var edge: Color = Palette.steel.opacity(0.45)
    var tab = false

    var body: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: metrics.cornerRadius, bottomLeadingRadius: tab ? 0 : metrics.cornerRadius,
            bottomTrailingRadius: tab ? 0 : metrics.cornerRadius, topTrailingRadius: metrics.cornerRadius
        )
        shape.fill(Palette.face.opacity(metrics.backingOpacity))
            .overlay(shape.strokeBorder(edge, lineWidth: metrics.edgeWidth))
    }
}

/// One ramp for every grade and tier: the brighter, the better. Gold at the top, ember at the bottom.
enum GradeColor {
    static let best = Palette.gold

    static func fill(_ grade: AugmentGrade?) -> Color {
        switch grade {
        case .s: return Palette.brightGold
        case .a: return Palette.cream
        case .b: return Palette.steel
        case .c: return Palette.slate
        case .d: return Palette.ember
        case nil: return Palette.slate.opacity(0.6)
        }
    }

    /// The word that opens a note takes the game's keyword colour for its kind.
    static func kind(_ label: String?) -> Color {
        switch label {
        case "Synergy": return Palette.heal
        case "Conflict": return Palette.ember
        default: return Palette.gold
        }
    }
}

/// The small gold diamond the client uses on its rules. It marks the best card's badge.
private struct Diamond: View {
    let size: CGFloat

    var body: some View {
        Rectangle()
            .fill(Palette.brightGold)
            .overlay(Rectangle().strokeBorder(Palette.face, lineWidth: 1))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(45))
    }
}

/// One card's badge: a tab on the card with its letter, the grade in words, and one line on how the card relates to the champion.
private struct Badge: View {
    let card: OverlayContent.Card?
    let plan: BadgePlan
    let metrics: OverlayMetrics

    private var best: Bool { card?.best == true }

    var body: some View {
        HStack(alignment: .center, spacing: metrics.gradeGap) {
            Text(card?.grade?.rawValue ?? "\u{2013}")
                .font(.system(size: metrics.gradeLetterSize, weight: .bold, design: .serif))
                .foregroundStyle(GradeColor.fill(card?.grade))
                .frame(width: metrics.gradeSize, height: metrics.gradeSize)
            VStack(alignment: .leading, spacing: metrics.lineGap) {
                headline
                if let card, let fit = card.fit, plan.noteLines > 0 {
                    note(label: card.fitLabel, note: fit)
                        .lineLimit(plan.noteLines)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .multilineTextAlignment(.leading)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(metrics.badgePadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Plate(metrics: metrics, edge: best ? Palette.gold : Palette.steel.opacity(0.45), tab: true))
        .overlay(alignment: .top) {
            if best {
                Diamond(size: metrics.diamondSize).offset(y: -metrics.diamondSize / 2)
            }
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var headline: some View {
        let words = Text(card == nil ? "Not read" : (card?.verdict ?? "No data yet"))
            .font(.system(size: metrics.leadSize, weight: .semibold, design: .serif))
            .foregroundStyle(card?.verdict == nil ? Palette.slate : Palette.cream)
            .lineLimit(1)
        // The verdict is never squeezed: in a narrow badge the gold edge and the diamond alone mark the best card.
        ViewThatFits(in: .horizontal) {
            if best {
                HStack(alignment: .firstTextBaseline, spacing: metrics.gradeGap) {
                    words.fixedSize()
                    Spacer(minLength: 0)
                    Text("Best of these")
                        .font(.system(size: metrics.captionSize, weight: .medium, design: .serif).italic())
                        .foregroundStyle(Palette.brightGold)
                        .fixedSize()
                }
            }
            words.minimumScaleFactor(0.7)
        }
        .frame(height: NotePlan.lineHeight(metrics.leadSize), alignment: .leading)
    }

    private func note(label: String?, note: String) -> Text {
        let body = Text(note)
            .font(.system(size: metrics.captionSize))
            .foregroundColor(Palette.cream.opacity(metrics.secondaryOpacity))
        guard let label else { return body }
        return Text(label + "  ")
            .font(.system(size: metrics.captionSize, weight: .semibold))
            .foregroundColor(GradeColor.kind(label)) + body
    }
}

private struct BuildColumn: View {
    let champion: OverlayContent.Champion
    let builds: [OverlayContent.Build]
    /// AramMeta's terms: its name wherever its data shows. The link is in the main window.
    let credit: Bool
    @ObservedObject var icons: IconCache
    let metrics: OverlayMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.buildPadding) {
            HStack(spacing: 8) {
                IconSquare(
                    image: icons.image(champion.id.map(IconCache.Key.champion)), name: champion.name,
                    size: metrics.portraitSize, corner: metrics.portraitSize / 2
                )
                .overlay(Circle().strokeBorder(Palette.gold.opacity(0.8), lineWidth: metrics.edgeWidth))
                VStack(alignment: .leading, spacing: 0) {
                    Text(champion.name)
                        .font(.system(size: metrics.leadSize, weight: .semibold, design: .serif))
                        .foregroundStyle(Palette.cream)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if let role = champion.role {
                        Text(role)
                            .font(.system(size: metrics.captionSize))
                            .foregroundStyle(Palette.slate)
                            .lineLimit(BuildColumnLayout.roleMaxLines)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            ForEach(builds, id: \.name) { build in
                VStack(alignment: .leading, spacing: 4) {
                    (Text(build.name)
                        .font(.system(size: metrics.bodySize, weight: .semibold, design: .serif))
                        .foregroundColor(Palette.cream)
                        + Text("  " + build.reason)
                        .font(.system(size: metrics.captionSize))
                        .foregroundColor(Palette.slate))
                        .lineLimit(BuildColumnLayout.reasonMaxLines)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: metrics.iconGap) {
                        ForEach(Array(build.items.enumerated()), id: \.offset) { _, item in
                            IconSquare(
                                image: icons.image(item.id.map(IconCache.Key.item)), name: item.name,
                                size: metrics.iconSize, corner: metrics.iconCorner
                            )
                            .overlay(RoundedRectangle(cornerRadius: metrics.iconCorner).strokeBorder(Palette.gold.opacity(0.45), lineWidth: 1))
                        }
                    }
                }
            }

            if builds.isEmpty {
                Text("No build notes yet")
                    .font(.system(size: metrics.captionSize))
                    .foregroundStyle(Palette.slate)
            }
            if credit {
                Text(AugmentTiers.attribution)
                    .font(.system(size: metrics.captionSize))
                    .foregroundStyle(Palette.slate)
            }
        }
        .padding(metrics.buildPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Plate(metrics: metrics))
        .clipped()
    }
}

/// An item or champion icon at a fixed size. Until the picture arrives, and when it never does,
/// a neutral square with the first letters keeps the layout still.
struct IconSquare: View {
    let image: CGImage?
    let name: String
    let size: CGFloat
    let corner: CGFloat
    var onDark = true

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
            } else {
                ZStack {
                    (onDark ? Color.white.opacity(0.14) : Color.primary.opacity(0.1))
                    Text(IconPlaceholder.letters(for: name))
                        .font(.system(size: max(8, size * 0.38), weight: .semibold))
                        .foregroundStyle(onDark ? Color.white.opacity(0.7) : Color.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: corner))
        .accessibilityElement()
        .accessibilityLabel(name)
    }
}

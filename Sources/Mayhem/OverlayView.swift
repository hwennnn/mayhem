import MayhemCore
import SwiftUI

/// The in-game overlay: a badge above each card with its Fit score, and a narrow build column on the left.
struct OverlayView: View {
    let content: OverlayContent
    @ObservedObject var icons: IconCache
    /// Fixed sizes, for tests. Nil sizes everything for the window it is drawn in.
    var fixedMetrics: OverlayMetrics?
    /// False when the builds have their own panel that stays up all game; then only the badges are drawn here.
    var showsBuilds = true

    var body: some View {
        GeometryReader { proxy in
            let sized = fixedMetrics ?? OverlayMetrics.fitted(to: proxy.size)
            let metrics = content.slots.isEmpty ? sized : (content.centres.map { sized.columns(at: $0) } ?? sized.columns(content.slots.count))
            let badges = BadgeLayout.make(window: proxy.size, height: metrics.scoreSize, metrics: metrics)
            let builds = BuildColumnLayout.make(window: proxy.size, metrics: metrics)
            ZStack(alignment: .topLeading) {
                ForEach(Array(content.slots.enumerated()), id: \.offset) { index, card in
                    let frame = badges.frames[index]
                    Badge(card: card, metrics: metrics)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                }

                if showsBuilds, let champion = content.champion {
                    BuildColumn(champion: champion, builds: content.builds, credit: !content.simulation, icons: icons, metrics: metrics)
                        .frame(width: builds.frame.width)
                        .frame(height: builds.frame.height, alignment: .leading)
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
}

/// The panel everything on the overlay is drawn on: the card's face with a thin steel edge.
struct Plate: View {
    let metrics: OverlayMetrics
    var edge: Color = Palette.steel.opacity(0.45)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: metrics.cornerRadius)
        shape.fill(Palette.face.opacity(metrics.backingOpacity))
            .overlay(shape.strokeBorder(edge, lineWidth: metrics.edgeWidth))
    }
}

/// Keep the digit on the card centre even when a limited-evidence cue is present.
private struct Badge: View {
    let card: OverlayContent.Card?
    let metrics: OverlayMetrics

    var body: some View {
        let score = card?.score
        let limited = score?.limited == true
        Text(score.map { String($0.value) } ?? "—")
            .font(.system(size: metrics.scoreFontSize, weight: .semibold).monospacedDigit())
            .foregroundStyle(score == nil || limited ? Palette.steel : Palette.cream)
            .lineLimit(1)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .trailing) {
                if limited {
                    Text("?")
                        .font(.system(size: metrics.scoreFontSize * 0.58, weight: .semibold))
                        .foregroundStyle(Palette.steel)
                        .padding(.trailing, metrics.scoreSize * 0.18)
                }
            }
            .background(Plate(metrics: metrics))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(card?.spokenScore ?? "Card unread")
    }
}

struct BuildColumn: View {
    let champion: OverlayContent.Champion
    let builds: [OverlayContent.Build]
    /// AramMeta's terms: its name wherever its data shows. The link is in the main window.
    let credit: Bool
    @ObservedObject var icons: IconCache
    let metrics: OverlayMetrics
    /// Draws the grip that says the header can be dragged.
    var grip = false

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
                if grip {
                    Spacer(minLength: 0)
                    Grip(size: metrics.captionSize)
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
                Link(AugmentTiers.attribution, destination: ChampionTiers.siteURL)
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

/// Six small dots, the usual sign for "drag here".
private struct Grip: View {
    let size: CGFloat

    var body: some View {
        let dot: CGFloat = max(2, (size / 5).rounded())
        HStack(spacing: dot) {
            ForEach(0..<2, id: \.self) { _ in
                VStack(spacing: dot) {
                    ForEach(0..<3, id: \.self) { _ in
                        Circle().fill(Palette.slate.opacity(0.8)).frame(width: dot, height: dot)
                    }
                }
            }
        }
        .accessibilityHidden(true)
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

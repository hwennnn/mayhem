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
            let metrics = (fixedMetrics ?? OverlayMetrics.fitted(to: proxy.size)).columns(content.slots.count)
            let textWidth = BadgeLayout.textWidth(badgeWidth: BadgeLayout.width(window: proxy.size, metrics: metrics), metrics: metrics)
            let plans = content.slots.map { BadgePlan.make($0, textWidth: textWidth, metrics: metrics) }
            let badges = BadgeLayout.make(window: proxy.size, height: plans.map(\.height).max() ?? 0, metrics: metrics)
            let builds = BuildColumnLayout.make(window: proxy.size, metrics: metrics)
            ZStack(alignment: .topLeading) {
                ForEach(Array(content.slots.enumerated()), id: \.offset) { index, card in
                    let frame = badges.frames[index]
                    Badge(card: card, plan: plans[index], metrics: metrics)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX, y: frame.minY)
                }

                if let last = badges.frames.last, content.slots.contains(where: { $0?.grade != nil }) {
                    // AramMeta's terms: its name wherever its data shows. The link is in the main window.
                    Text(AugmentTiers.attribution)
                        .font(.system(size: metrics.captionSize))
                        .foregroundStyle(.white.opacity(metrics.secondaryOpacity))
                        .padding(.horizontal, metrics.badgePadding / 2)
                        .background(Plate(metrics: metrics))
                        .frame(width: last.width, alignment: .trailing)
                        .offset(x: last.minX, y: max(0, last.minY - NotePlan.lineHeight(metrics.captionSize) - metrics.lineGap))
                }

                if let champion = content.champion {
                    BuildColumn(champion: champion, builds: content.builds, icons: icons, metrics: metrics)
                        .frame(width: builds.frame.width)
                        .frame(height: builds.frame.height, alignment: .leading)
                        .offset(x: builds.frame.minX, y: builds.frame.minY)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
    }
}

/// The one dark backing used everywhere on the overlay.
private struct Plate: View {
    let metrics: OverlayMetrics

    var body: some View {
        RoundedRectangle(cornerRadius: metrics.cornerRadius)
            .fill(Color.black.opacity(metrics.backingOpacity))
    }
}

enum GradeColor {
    static let best = Color(red: 0.96, green: 0.77, blue: 0.09)

    static func fill(_ grade: AugmentGrade?) -> Color {
        switch grade {
        case .s: return Color(red: 0.96, green: 0.77, blue: 0.09)
        case .a: return Color(red: 0.36, green: 0.78, blue: 0.45)
        case .b: return Color(red: 0.35, green: 0.66, blue: 0.90)
        case .c: return Color(red: 0.60, green: 0.63, blue: 0.67)
        case .d: return Color(red: 0.90, green: 0.28, blue: 0.30)
        case nil: return Color.white.opacity(0.14)
        }
    }
}

/// One card's badge: the letter, the grade in words, and one line on how the card relates to the champion.
private struct Badge: View {
    let card: OverlayContent.Card?
    let plan: BadgePlan
    let metrics: OverlayMetrics

    var body: some View {
        HStack(alignment: .top, spacing: metrics.gradeGap) {
            Text(card?.grade?.rawValue ?? "?")
                .font(.system(size: metrics.gradeLetterSize, weight: .semibold))
                .foregroundStyle(card?.grade == nil ? Color.white.opacity(metrics.mutedOpacity) : Color.black)
                .frame(width: metrics.gradeSize, height: metrics.gradeSize)
                .background(RoundedRectangle(cornerRadius: metrics.cornerRadius).fill(GradeColor.fill(card?.grade)))
            VStack(alignment: .leading, spacing: metrics.lineGap) {
                headline
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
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
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Plate(metrics: metrics))
        .overlay {
            if card?.best == true {
                RoundedRectangle(cornerRadius: metrics.cornerRadius)
                    .strokeBorder(GradeColor.best, lineWidth: metrics.bestBorder)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var headline: Text {
        guard let card else {
            return Text("Not read").font(.system(size: metrics.leadSize)).foregroundColor(.white.opacity(metrics.mutedOpacity))
        }
        let words = Text(card.verdict ?? "No data yet")
            .font(.system(size: metrics.leadSize, weight: .semibold))
            .foregroundColor(.white.opacity(card.verdict == nil ? metrics.mutedOpacity : metrics.primaryOpacity))
        guard card.best else { return words }
        return Text("BEST HERE  ")
            .font(.system(size: metrics.captionSize, weight: .semibold))
            .foregroundColor(GradeColor.best) + words
    }

    private func note(label: String?, note: String) -> Text {
        let body = Text(note)
            .font(.system(size: metrics.captionSize))
            .foregroundColor(.white.opacity(metrics.secondaryOpacity))
        guard let label else { return body }
        return Text(label + "  ")
            .font(.system(size: metrics.captionSize, weight: .semibold))
            .foregroundColor(.white.opacity(metrics.mutedOpacity)) + body
    }
}

private struct BuildColumn: View {
    let champion: OverlayContent.Champion
    let builds: [OverlayContent.Build]
    @ObservedObject var icons: IconCache
    let metrics: OverlayMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                IconSquare(
                    image: icons.image(champion.id.map(IconCache.Key.champion)), name: champion.name,
                    size: metrics.portraitSize, corner: metrics.portraitSize / 2
                )
                VStack(alignment: .leading, spacing: 0) {
                    Text(champion.name)
                        .font(.system(size: metrics.leadSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if let role = champion.role {
                        Text(role)
                            .font(.system(size: metrics.captionSize))
                            .foregroundStyle(.white.opacity(metrics.mutedOpacity))
                            .lineLimit(BuildColumnLayout.roleMaxLines)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            ForEach(builds, id: \.name) { build in
                VStack(alignment: .leading, spacing: 4) {
                    (Text(build.name)
                        .font(.system(size: metrics.bodySize, weight: .semibold))
                        .foregroundColor(.white)
                        + Text("  " + build.reason)
                        .font(.system(size: metrics.captionSize))
                        .foregroundColor(.white.opacity(metrics.mutedOpacity)))
                        .lineLimit(BuildColumnLayout.reasonMaxLines)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: metrics.iconGap) {
                        ForEach(Array(build.items.enumerated()), id: \.offset) { _, item in
                            IconSquare(
                                image: icons.image(item.id.map(IconCache.Key.item)), name: item.name,
                                size: metrics.iconSize, corner: metrics.iconCorner
                            )
                        }
                    }
                }
            }

            if builds.isEmpty {
                Text("No build notes yet")
                    .font(.system(size: metrics.captionSize))
                    .foregroundStyle(.white.opacity(metrics.mutedOpacity))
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

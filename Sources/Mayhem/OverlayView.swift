import MayhemCore
import SwiftUI

/// The in-game overlay: one slim band of notes along the top edge and a narrow build column on the left.
struct OverlayView: View {
    let content: OverlayContent
    @ObservedObject var icons: IconCache
    /// Fixed sizes, for tests. Nil sizes everything for the window it is drawn in.
    var fixedMetrics: OverlayMetrics?

    var body: some View {
        GeometryReader { proxy in
            let metrics = (fixedMetrics ?? OverlayMetrics.fitted(to: proxy.size)).columns(content.slots.count)
            let resting = BandLayout.make(window: proxy.size, metrics: metrics)
            let textWidth = BandLayout.textWidth(columnWidth: resting.columnWidth, metrics: metrics)
            let plans = content.slots.map { NotePlan.make($0, textWidth: textWidth, metrics: metrics) }
            let band = BandLayout.make(window: proxy.size, needed: plans.map(\.height).max() ?? 0, metrics: metrics)
            let builds = BuildColumnLayout.make(window: proxy.size, metrics: metrics)
            ZStack(alignment: .topLeading) {
                NoteBand(slots: content.slots, plans: plans, layout: band, metrics: metrics)
                    .frame(width: band.frame.width, height: band.frame.height)
                    .offset(x: band.frame.minX, y: band.frame.minY)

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

/// The one dark backing used everywhere on the overlay. No border.
private struct Plate: View {
    let metrics: OverlayMetrics
    var corners: CGFloat?
    var topFlush = false

    var body: some View {
        let radius = corners ?? metrics.cornerRadius
        UnevenRoundedRectangle(
            topLeadingRadius: topFlush ? 0 : radius, bottomLeadingRadius: radius,
            bottomTrailingRadius: radius, topTrailingRadius: topFlush ? 0 : radius
        )
        .fill(Color.black.opacity(metrics.backingOpacity))
    }
}

private struct NoteBand: View {
    let slots: [OverlayContent.Card?]
    let plans: [NotePlan]
    let layout: BandLayout
    let metrics: OverlayMetrics

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(slots.enumerated()), id: \.offset) { index, card in
                NoteColumn(card: card, plan: plans[index], metrics: metrics)
                    .frame(width: layout.columnWidth, height: layout.frame.height)
                    .overlay(alignment: .leading) {
                        if index > 0 {
                            Rectangle()
                                .fill(Color.white.opacity(metrics.hairlineOpacity))
                                .frame(width: 1)
                                .padding(.vertical, metrics.bandPadding + 2)
                        }
                    }
            }
        }
        .background(Plate(metrics: metrics, topFlush: true))
        .clipped()
    }
}

/// Every slot gets this same column: the name (small, it only confirms the match), the effect as
/// the leading line, then one labelled line on how it relates to the champion.
private struct NoteColumn: View {
    let card: OverlayContent.Card?
    let plan: NotePlan
    let metrics: OverlayMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: metrics.lineGap) {
            Text(card?.title ?? "Not read")
                .font(.system(size: metrics.captionSize))
                .foregroundStyle(.white.opacity(metrics.mutedOpacity))
                .lineLimit(1)
                .layoutPriority(3)
            if let card {
                if let effect = card.effect {
                    Text(effect)
                        .font(.system(size: plan.effectSize, weight: .semibold))
                        .foregroundStyle(.white.opacity(metrics.primaryOpacity))
                        .lineLimit(max(plan.effectLines, 1))
                        .fixedSize(horizontal: false, vertical: true)
                        .layoutPriority(2)
                    if let fit = card.fit {
                        // The fit note is the point of the overlay: it gets the lines it was measured to need.
                        fitLine(label: card.fitLabel, note: fit)
                            .lineLimit(max(plan.fitLines, 1))
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(4)
                    }
                } else {
                    Text("No note yet")
                        .font(.system(size: metrics.bodySize))
                        .foregroundStyle(.white.opacity(metrics.mutedOpacity))
                        .lineLimit(1)
                }
            }
        }
        .multilineTextAlignment(.leading)
        .truncationMode(.tail)
        .frame(maxWidth: metrics.columnTextMaxWidth, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, metrics.columnPadding)
        .padding(.vertical, metrics.bandPadding)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private func fitLine(label: String?, note: String) -> Text {
        let body = Text(note)
            .font(.system(size: plan.fitSize))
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

import AppKit
import CoreGraphics
import MayhemCore
import SwiftUI

/// The champion list shown beside champion select: who is on offer, strongest first, with the tier label AramMeta gives each.
struct LobbyContent: Equatable {
    struct Row: Equatable, Identifiable {
        let id: String
        let name: String
        let tier: TierLabel
        /// Only the player's own champion carries its role.
        let role: String?
    }

    /// A full team and most of a full bench. The list is ordered strongest first, so the cap drops the weakest.
    static let maxRows = 13

    let rows: [Row]
    /// Champions left out because the list is capped.
    let more: Int
    /// The first footer line: where the tiers come from.
    var credit = ChampionTiers.attribution
    /// The quiet, click-through part of the footer under the credit.
    var footnote: String
    /// Shown instead of rows when nothing was read.
    let emptyLine: String?

    /// Height the role lines add below their rows.
    var roleHeight: CGFloat {
        var height: CGFloat = 0
        for row in rows {
            if let role = row.role { height += LobbyLayout.roleHeight(role) }
        }
        return height
    }

    static func make(championIDs: [String], current: String? = nil, store: ContentStore, tiers: TierSource, maxRows: Int = maxRows) -> LobbyContent {
        var seen = Set<String>()
        let known = championIDs.filter { seen.insert($0).inserted }.compactMap { id in store.champions.first { $0.id == id } }
        // Strongest first, so the top of the list is the answer. Equal tiers keep the order they were read in.
        let ordered = known.enumerated().sorted { a, b in
            let first: Int = TierBadge.rank(tiers.label(for: a.element.id))
            let second: Int = TierBadge.rank(tiers.label(for: b.element.id))
            return first != second ? first < second : a.offset < b.offset
        }.map(\.element)
        let rows = ordered.prefix(maxRows).map { profile in
            Row(
                id: profile.id, name: profile.name, tier: tiers.label(for: profile.id),
                role: profile.id == current ? ChampionRole.text(for: profile) : nil
            )
        }
        return LobbyContent(
            rows: Array(rows), more: max(0, known.count - maxRows),
            footnote: footnote(tiersPatch: tiers.patch),
            emptyLine: known.isEmpty ? "No champions read yet" : nil
        )
    }

    /// The list for a public picture: made-up tiers, and a footer that says so instead of naming a source.
    static func sample(championIDs: [String], current: String?, store: ContentStore) -> LobbyContent {
        var content = make(championIDs: championIDs, current: current, store: store, tiers: PictureTiers())
        content.credit = PictureTiers.credit
        content.footnote = PictureTiers.footnote
        return content
    }

    /// Labels are only shown for our own patch; otherwise every champion is Unranked and the footer says why.
    static func footnote(tiersPatch: String?) -> String {
tiersPatch.map { "patch \(PatchName.display($0)) \u{00B7} sampled games" } ?? "tiers not loaded"
    }
}

/// Where the list sits: outside the client window's right edge when the screen has room, else inside its top-right corner.
struct LobbyLayout: Equatable {
    static let width: CGFloat = 216
    static let footerHeight: CGFloat = 40
    static let rowHeight: CGFloat = 32
    static let inset: CGFloat = 8

    let frame: CGRect
    let outside: Bool

    /// The role sits on its own lines under the name, across the row, so it is never cut off beside the tier.
    static let roleIndent: CGFloat = 32
    static let roleLineHeight: CGFloat = 13
    static let roleMaxLines = 2

    static func roleLines(_ role: String, captionSize: CGFloat = OverlayMetrics.standard.captionSize) -> Int {
        let text = NSAttributedString(string: role, attributes: [.font: NSFont.systemFont(ofSize: captionSize)])
        let width: CGFloat = Self.width - 2 * inset - roleIndent - NotePlan.safety
        return max(1, NotePlan.lines(text, width: width))
    }

    static func roleHeight(_ role: String) -> CGFloat {
        CGFloat(min(roleLines(role), roleMaxLines)) * roleLineHeight + 2
    }

    static func height(rows: Int, more: Bool, roles: CGFloat = 0) -> CGFloat {
        let list: CGFloat = CGFloat(max(rows, 1)) * rowHeight
        let moreLine: CGFloat = more ? 20 : 0
        let footer: CGFloat = footerHeight
        return list + roles + moreLine + footer + 2 * inset
    }

    /// `window` and `screen` share one coordinate space with a top-left origin.
    static func make(window: CGRect, screen: CGRect, rows: Int, more: Bool, roles: CGFloat = 0) -> LobbyLayout {
        let height = min(height(rows: rows, more: more, roles: roles), window.height - 2 * inset)
        let outside = window.maxX + inset + width <= screen.maxX
        let x = outside ? window.maxX + inset : window.maxX - inset - width
        return LobbyLayout(frame: CGRect(x: x, y: window.minY + inset, width: width, height: height), outside: outside)
    }
}

extension LobbyLayout {
    /// The same placement in AppKit screen coordinates (origin bottom-left).
    static func appKitFrame(window: CGRect, screen: CGRect, rows: Int, more: Bool, roles: CGFloat = 0) -> CGRect {
        let wanted: CGFloat = height(rows: rows, more: more, roles: roles)
        let height: CGFloat = min(wanted, window.height - 2 * inset)
        let outside: Bool = window.maxX + inset + width <= screen.maxX
        let x: CGFloat = outside ? window.maxX + inset : window.maxX - inset - width
        let y: CGFloat = window.maxY - inset - height
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Where the words "Data: AramMeta" sit inside the list panel, in the same coordinates as `panel`.
    static func linkFrame(panel: CGRect) -> CGRect {
        let lineHeight: CGFloat = 14
        let y: CGFloat = panel.minY + inset + lineHeight
        return CGRect(x: panel.minX + inset, y: y, width: 88, height: lineHeight)
    }
}

struct LobbyListView: View {
    let content: LobbyContent
    @ObservedObject var icons: IconCache
    var metrics = OverlayMetrics.standard

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let empty = content.emptyLine {
                Text(empty)
                    .font(.system(size: metrics.bodySize))
                    .foregroundStyle(.white.opacity(metrics.mutedOpacity))
                    .frame(height: LobbyLayout.rowHeight)
            }
            ForEach(content.rows) { row in
                HStack(spacing: 8) {
                    IconSquare(image: icons.image(.champion(row.id)), name: row.name, size: 24, corner: 12)
                    Text(row.name)
                        .font(.system(size: metrics.leadSize, weight: row.role == nil ? .regular : .semibold, design: .serif))
                        .foregroundStyle(Palette.cream)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                    // The tier is set as type in the ramp's colour, not as a chip: the list stays quiet and the top stands out.
                    Text(TierBadge.text(row.tier))
                        .font(TierBadge.color(row.tier) == nil ? .system(size: metrics.captionSize) : .system(size: metrics.leadSize + 2, weight: .bold, design: .serif))
                        .foregroundStyle(TierBadge.color(row.tier) ?? Palette.slate)
                        .frame(width: TierBadge.width, alignment: .trailing)
                }
                .frame(height: LobbyLayout.rowHeight)
                .accessibilityElement(children: .combine)
                if let role = row.role {
                    Text(role)
                        .font(.system(size: metrics.captionSize))
                        .foregroundStyle(.white.opacity(metrics.mutedOpacity))
                        .lineLimit(LobbyLayout.roleMaxLines)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, LobbyLayout.roleIndent)
                        .frame(height: LobbyLayout.roleHeight(role), alignment: .topLeading)
                }
            }
            if content.more > 0 {
                Text("+\(content.more) more")
                    .font(.system(size: metrics.captionSize))
                    .foregroundStyle(.white.opacity(metrics.mutedOpacity))
                    .frame(height: 20)
            }
            VStack(alignment: .leading, spacing: 0) {
                // Drawn as text: the list never takes clicks. A tiny panel over these words opens the link.
                Text(content.credit)
                    .font(.system(size: metrics.captionSize))
                    .foregroundStyle(.white.opacity(metrics.secondaryOpacity))
                    .underline()
                    .frame(height: 14)
                Text(content.footnote)
                    .font(.system(size: metrics.captionSize))
                    .foregroundStyle(.white.opacity(metrics.mutedOpacity))
                    .lineLimit(1)
                    .frame(height: 14)
            }
            .frame(height: LobbyLayout.footerHeight, alignment: .bottomLeading)
        }
        .padding(LobbyLayout.inset)
        .frame(width: LobbyLayout.width, alignment: .leading)
        .background(Plate(metrics: metrics))
    }
}

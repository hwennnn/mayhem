import SwiftUI
import Foundation
import MayhemCore

/// Where champion tier labels come from. Core's `ChampionTiers` is the real one.
protocol TierSource: AnyObject {
    /// The patch the labels belong to, or nil while every champion is unranked.
    var patch: String? { get }
    func label(for championID: String) -> TierLabel
    func championURL(for championID: String) -> URL
    /// Fetches fresh labels when they are missing or belong to another patch. Never blocks a frame.
    func refreshIfNeeded() async
}

extension TierSource {
    func refreshIfNeeded() async {}
}

extension ChampionTiers: TierSource {}

/// No labels at all: every champion is "Unranked". Used offline and until real labels exist.
final class NoTiers: TierSource {
    let patch: String? = nil
    func label(for championID: String) -> TierLabel { .unranked }
    func championURL(for championID: String) -> URL { ChampionTiers.siteURL }
}

/// The app's one source of tier labels: what AramMeta published, kept on disk between launches.
enum AppTiers {
    static var cacheFile: URL {
        IconCache.cacheDirectory.appendingPathComponent("tiers.json")
    }

    /// Reads the cache only. Labels appear after a launch of the app has fetched them.
    static func cached(store: ContentStore) -> ChampionTiers {
        ChampionTiers(store: store, cacheFile: cacheFile)
    }
}

/// How a tier label is drawn: the source's own text in a fixed-width badge, stepped by weight and opacity only.
enum TierBadge {
    static let width: CGFloat = 56

    enum Emphasis: Equatable {
        case strong, normal, quiet
    }

    static func text(_ label: TierLabel) -> String {
        label.rawValue
    }

    /// Lower is better; Unranked sorts last.
    static func rank(_ label: TierLabel) -> Int {
        TierLabel.allCases.firstIndex(of: label) ?? TierLabel.allCases.count
    }

    /// The badge's fill: warm for the top tiers, cooling down the list. Nil leaves the quiet grey.
    static func fill(_ label: TierLabel) -> Color? {
        switch label {
        case .op: return Color(red: 0.85, green: 0.72, blue: 1.0)
        case .t1: return GradeColor.fill(.s)
        case .t2: return GradeColor.fill(.a)
        case .t3: return GradeColor.fill(.b)
        case .t4: return GradeColor.fill(.c)
        case .t5: return GradeColor.fill(.d)
        case .unranked: return nil
        }
    }

    static func emphasis(_ label: TierLabel) -> Emphasis {
        switch label {
        case .op, .t1: return .strong
        case .t2, .t3: return .normal
        case .t4, .t5, .unranked: return .quiet
        }
    }
}

/// One champion as the Champions list shows it.
struct ChampionRow: Equatable, Identifiable {
    let id: String
    let name: String
    let role: String?
    let tier: TierLabel
    let builds: [OverlayContent.Build]

    static func all(store: ContentStore, tiers: TierSource) -> [ChampionRow] {
        store.champions.map { profile in
            ChampionRow(
                id: profile.id, name: profile.name, role: ChampionRole.text(for: profile), tier: tiers.label(for: profile.id),
                builds: profile.builds.prefix(NoteEngine.maxBuilds).map { OverlayContent.build($0, store: store) }
            )
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Rows whose name contains the search text, ignoring case, accents, spaces and punctuation.
    static func filter(_ rows: [ChampionRow], search: String) -> [ChampionRow] {
        let key = NameMatcher.normalise(search)
        return key.isEmpty ? rows : rows.filter { NameMatcher.normalise($0.name).contains(key) }
    }
}

/// The Play section's focal sentence, the line under it, and its one primary action.
struct PlayStatus: Equatable {
    enum Action: Equatable {
        case grantScreenRecording, tryDemo, stopDemo

        var title: String {
            switch self {
            case .grantScreenRecording: return "Grant Screen Recording"
            case .tryDemo: return "Try the Demo"
            case .stopDemo: return "Stop the Demo"
            }
        }
    }

    let sentence: String
    let detail: String
    let action: Action

    static func make(state: AppState, league: LeagueStatus) -> PlayStatus {
        if state.simulation {
            return PlayStatus(
                sentence: "Demo running", detail: "The picker on screen is a drawn mock. The notes over it are the real thing.",
                action: .stopDemo
            )
        }
        let sentence: String
        var detail: String
        switch league {
        case .notRunning:
            sentence = "Waiting for League"
            detail = "Start an ARAM Mayhem game. Notes appear when the augment picker opens."
        case .clientOpen:
            sentence = "League is open"
            detail = "Notes appear in game, when the augment picker opens."
        case .gameNotAnswering, .loading:
            sentence = "Game loading"
            detail = "Notes appear when the augment picker opens."
        case let .inGame(_, level, offersAugments):
            let champion = state.snapshot.map(\.championName).flatMap { $0.isEmpty ? nil : $0 }
            sentence = "In game: " + [champion, "level \(level)"].compactMap { $0 }.joined(separator: ", ")
            detail = offersAugments ? "Notes appear when the augment picker opens." : "This mode has no augments, so there is nothing to read."
        }
        if state.permission == .missing {
            detail = "Mayhem reads the augment names from the screen, and macOS needs your permission for that. \(Readiness.restartHint)"
            return PlayStatus(sentence: sentence, detail: detail, action: .grantScreenRecording)
        }
        return PlayStatus(sentence: sentence, detail: detail, action: .tryDemo)
    }
}

enum RerollTips {
    /// The placeholder Core ships while no tips are written. It is not shown to the player.
    static let placeholder = "General reroll tips are not written yet."

    static func shown(_ tips: [String]) -> [String] {
        tips.filter { $0 != placeholder && DisplayGuard.violations(inRerollTip: $0).isEmpty }
    }
}

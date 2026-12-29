import CoreGraphics
import Foundation
import MayhemCore

enum ScreenPermission: Equatable {
    case granted
    case missing

    var diagnostic: PermissionState {
        self == .granted ? .granted : .denied
    }
}

/// What the last capture looked like. Numbers only; the picture itself is never kept.
struct CaptureInfo: Equatable {
    var windowSize: CGSize
    var pixelWidth: Int
    var pixelHeight: Int
    var scale: Double
    /// False when the frame was drawn in memory instead of captured from the screen.
    var real: Bool
}

/// The one state value. The tracker in Core decides phase and offer; the rest is what the app sees around it.
struct AppState: Equatable {
    var phase: GamePhase = .noGame
    var snapshot: GameSnapshot?
    var offer: SessionTracker.Offer?
    var notes: OfferNotes?
    var api: APIOutcome?
    var permission: ScreenPermission = .missing
    var overlayHidden = false
    /// Demo or rehearsal: the picker on screen is a drawn mock.
    var simulation = false
    /// Frame of the game window in AppKit screen coordinates, and its window layer.
    var windowFrame: CGRect?
    var windowLayer = 0
    /// The game is the frontmost app and its window is on screen.
    var gameFront = false
    var lastCapture: CaptureInfo?
    var lastRead: ReadStats?
    /// Letters for the champion being played, by augment id. Empty until they have been fetched.
    var grades: [String: AugmentRating] = [:]
    /// What players build on this champion. Empty until fetched; the written build notes show meanwhile.
    var itemPaths: [ItemPath] = []
    var match = 0
    var confirmed = Set<String>()
    var inferClicks = false
    var inferred = Set<String>()
    var recent: [String] = []
    var scores: [String: FitScore] = [:]
    // Freeze provider evidence until the picker closes, including across rerolls.
    var offerGrades: [String: AugmentRating] = [:]
    var offerOverall: [String: AugmentRating] = [:]
    /// Letters across every champion, for cards the champion's own data lacks.
    var overallGrades: [String: AugmentRating] = [:]
    /// The item shop is open in the game. Set by a look that saw its labels, cleared by two that did not.
    var shopOpen = false
}

enum StatusLine {
    static func text(for state: AppState) -> String {
        let line: String
        switch state.phase {
        case .noGame:
            line = "No game"
        case .loading:
            line = "Loading"
        case .inGame:
            line = inGame(state.snapshot)
        case .picker:
            let titles = state.notes?.cards.map(\.title) ?? []
            line = titles.isEmpty ? inGame(state.snapshot) : "Picker read: " + titles.joined(separator: ", ")
        }
        return state.simulation ? "Simulation. \(line)" : line
    }

    private static func inGame(_ snapshot: GameSnapshot?) -> String {
        guard let snapshot else { return "In game" }
        let champion = snapshot.championName.isEmpty ? "unknown champion" : snapshot.championName
        let mode = snapshot.gameMode.isEmpty ? "unknown" : snapshot.gameMode
        return "In game: \(champion) level \(snapshot.level), mode \(mode)"
    }
}

/// Everything the notes are worked out from. They are worked out again when any of it changes.
struct NoteInputs: Equatable {
    let augmentIDs: [String]?
    let champion: String?
    /// Owned items decide which build is listed first, so buying one while the picker is open counts.
    let items: [String]

    init(offer: SessionTracker.Offer?, champion: String?, snapshot: GameSnapshot?) {
        augmentIDs = offer?.augmentIDs
        self.champion = champion
        items = snapshot?.items ?? []
    }
}

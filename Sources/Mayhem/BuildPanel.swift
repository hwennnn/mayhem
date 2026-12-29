import AppKit
import Combine
import MayhemCore
import SwiftUI

/// What the build panel shows. It stays up for the whole game, not only while an offer is open.
struct BuildContent: Equatable {
    let gameFrame: CGRect
    let windowLayer: Int
    let champion: OverlayContent.Champion
    let builds: [OverlayContent.Build]
    let simulation: Bool

    static func make(state: AppState, store: ContentStore) -> BuildContent? {
        guard !state.overlayHidden, state.gameFront, state.phase == .inGame || state.phase == .picker,
              let frame = state.windowFrame, let snapshot = state.snapshot,
              let champion = OverlayContent.champion(named: store.championName(of: snapshot), store: store)
        else { return nil }
        let paths = OverlayContent.builds(state: state, champion: champion.name, store: store)
        guard !paths.isEmpty else { return nil }
        return BuildContent(
            gameFrame: frame, windowLayer: state.windowLayer, champion: champion,
            builds: paths.map { OverlayContent.build($0, store: store) }, simulation: state.simulation
        )
    }
}

/// Where the build panel sits. The place is kept as a share of the game window, measured from its top left
/// corner, so it holds when the window moves or changes size.
enum BuildPlacement {
    static let key = "buildPanelPlace"

    static func metrics(game: CGSize) -> OverlayMetrics {
        OverlayMetrics.fitted(to: game).columns(4)
    }

    /// Narrow enough to stay left of the cards wherever the game draws them.
    static func width(game: CGSize) -> CGFloat {
        let metrics = metrics(game: game)
        let column: CGFloat = BuildColumnLayout.make(window: game, metrics: metrics).frame.width
        return min(column, (game.width * 0.115 - metrics.edgeInset).rounded(.down))
    }

    static func standard(game: CGSize) -> CGPoint {
        let metrics = metrics(game: game)
        let column = BuildColumnLayout.make(window: game, metrics: metrics).frame
        return CGPoint(x: column.minX / max(game.width, 1), y: column.minY / max(game.height, 1))
    }

    /// The panel's frame in AppKit coordinates, kept wholly inside the game window.
    static func frame(game: CGRect, size: CGSize, place: CGPoint) -> CGRect {
        let left: CGFloat = game.minX + place.x * game.width
        let top: CGFloat = game.maxY - place.y * game.height
        let x: CGFloat = min(max(game.minX, left), max(game.minX, game.maxX - size.width))
        let y: CGFloat = min(max(game.minY, top - size.height), max(game.minY, game.maxY - size.height))
        return CGRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    static func place(game: CGRect, frame: CGRect) -> CGPoint {
        CGPoint(x: (frame.minX - game.minX) / max(game.width, 1), y: (game.maxY - frame.maxY) / max(game.height, 1))
    }

    /// The strip over the panel's header that takes the drag. The rest of the panel lets clicks through to the game.
    static func handle(panel: CGRect, metrics: OverlayMetrics) -> CGRect {
        let height: CGFloat = min(panel.height, metrics.portraitSize + 2 * metrics.buildPadding)
        return CGRect(x: panel.minX, y: panel.maxY - height, width: panel.width, height: height)
    }

    static func saved(in defaults: UserDefaults) -> CGPoint? {
        guard let pair = defaults.array(forKey: key) as? [Double], pair.count == 2,
              pair.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 1 })
        else { return nil }
        return CGPoint(x: pair[0], y: pair[1])
    }

    static func save(_ place: CGPoint?, in defaults: UserDefaults) {
        guard let place else { return defaults.removeObject(forKey: key) }
        defaults.set([Double(min(max(place.x, 0), 1)), Double(min(max(place.y, 0), 1))], forKey: key)
    }
}

/// Takes the drag on the build panel's header. It never becomes key, so the game keeps the keyboard.
private final class DragView: NSView {
    var onDrag: ((CGPoint) -> Void)?
    var onDrop: (() -> Void)?
    var onReset: (() -> Void)?
    private var last: CGPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            last = nil
            onReset?()
        } else {
            last = NSEvent.mouseLocation
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let last else { return }
        let now = NSEvent.mouseLocation
        self.last = now
        onDrag?(CGPoint(x: now.x - last.x, y: now.y - last.y))
    }

    override func mouseUp(with event: NSEvent) {
        guard last != nil else { return }
        last = nil
        onDrop?()
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}

/// The builds in their own small panel, up for the whole game. The panel lets clicks through; a second panel
/// over its header takes a drag, and a double click there puts the panel back where it started.
@MainActor
final class BuildPanelController {
    let panel = OverlayPanel()
    private let handle = LinkPanel()
    private(set) var content: BuildContent?

    private let icons: IconCache
    private let defaults: UserDefaults
    private var host: NSHostingView<AnyView>?
    private var subscription: AnyCancellable?
    private var dragging = false

    init(model: AppModel, defaults: UserDefaults = .standard) {
        icons = model.icons
        self.defaults = defaults
        let drag = DragView()
        drag.onDrag = { [weak self] in self?.move(by: $0) }
        drag.onDrop = { [weak self] in self?.drop() }
        drag.onReset = { [weak self] in self?.reset() }
        handle.contentView = drag
        let store = model.store
        subscription = model.$state
            .map { BuildContent.make(state: $0, store: store) }
            .removeDuplicates()
            .sink { [weak self] in self?.show($0) }
    }

    private func show(_ content: BuildContent?) {
        self.content = content
        guard let content else {
            dragging = false
            panel.orderOut(nil)
            handle.orderOut(nil)
            return
        }
        let game = content.gameFrame
        let metrics = BuildPlacement.metrics(game: game.size)
        let width = BuildPlacement.width(game: game.size)
        icons.preload(
            ((content.champion.id).map { [IconCache.Key.champion($0)] } ?? [])
                + content.builds.flatMap(\.items).compactMap { $0.id.map(IconCache.Key.item) }
        )
        let view = AnyView(
            BuildColumn(champion: content.champion, builds: content.builds, credit: !content.simulation, icons: icons, metrics: metrics, grip: true)
                .frame(width: width)
        )
        let host = self.host ?? NSHostingView(rootView: view)
        host.rootView = view
        if self.host == nil {
            panel.contentView = host
            self.host = host
        }
        let size = CGSize(width: width, height: host.fittingSize.height.rounded(.up))
        if !dragging {
            let spot = BuildPlacement.saved(in: defaults) ?? BuildPlacement.standard(game: game.size)
            place(BuildPlacement.frame(game: game, size: size, place: spot), metrics: metrics)
        } else if panel.frame.size != size {
            // Keep the top edge still when the list grows or shrinks under the pointer.
            let origin = CGPoint(x: panel.frame.minX, y: panel.frame.maxY - size.height)
            place(CGRect(origin: origin, size: size), metrics: metrics)
        }
        let level = OverlayPanel.level(aboveWindowLayer: content.windowLayer)
        panel.level = level
        handle.level = NSWindow.Level(rawValue: level.rawValue + 1)
        panel.orderFrontRegardless()
        handle.orderFrontRegardless()
    }

    private func place(_ frame: CGRect, metrics: OverlayMetrics) {
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        let strip = BuildPlacement.handle(panel: frame, metrics: metrics)
        if handle.frame != strip { handle.setFrame(strip, display: false) }
    }

    private func move(by delta: CGPoint) {
        guard let content else { return }
        dragging = true
        let game = content.gameFrame
        let moved = panel.frame.offsetBy(dx: delta.x, dy: delta.y)
        let kept = BuildPlacement.frame(game: game, size: moved.size, place: BuildPlacement.place(game: game, frame: moved))
        place(kept, metrics: BuildPlacement.metrics(game: game.size))
    }

    private func drop() {
        guard dragging, let content else { return }
        dragging = false
        BuildPlacement.save(BuildPlacement.place(game: content.gameFrame, frame: panel.frame), in: defaults)
    }

    private func reset() {
        dragging = false
        BuildPlacement.save(nil, in: defaults)
        show(content)
    }
}

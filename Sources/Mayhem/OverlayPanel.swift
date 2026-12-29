import AppKit
import Combine
import SwiftUI

/// Click-through panel that floats over the game window. It never takes focus or input.
final class OverlayPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = Self.level(aboveWindowLayer: 0)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .canJoinAllApplications]
        hidesOnDeactivate = false
        sharingType = .none
        isReleasedWhenClosed = false
        animationBehavior = .none
    }

    /// Above the shielding level, and above the game window whatever layer it uses.
    static func level(aboveWindowLayer layer: Int) -> NSWindow.Level {
        NSWindow.Level(rawValue: max(Int(CGShieldingWindowLevel()) + 1, layer + 1))
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Shows, moves and hides the panel from the model's state; redraws only when the content changes.
@MainActor
final class OverlayController {
    let panel = OverlayPanel()
    private(set) var content: OverlayContent?
    /// Called after every change of what the overlay shows; the rehearsal listens here.
    var onChange: ((OverlayContent?) -> Void)?

    /// False once the builds have their own panel; see `BuildPanelController`.
    var drawsBuilds = true

    private let icons: IconCache
    private let offscreen: Bool
    private var host: NSHostingView<OverlayView>?
    private var subscription: AnyCancellable?

    /// `offscreen` lays the panel out without showing it; the screenshot flag and self-test use that.
    init(model: AppModel, offscreen: Bool = false) {
        self.offscreen = offscreen
        model.clickThroughPanel = panel
        icons = model.icons
        let store = model.store
        subscription = model.$state
            .map { OverlayContent.make(state: $0, store: store) }
            .removeDuplicates()
            .sink { [weak self] in self?.show($0) }
    }

    /// Shows fixed content, bypassing the model. Only the screenshot flag uses this.
    func present(_ content: OverlayContent) {
        subscription = nil
        show(content)
    }

    private func show(_ content: OverlayContent?) {
        self.content = content
        defer { onChange?(content) }
        guard let content else {
            panel.orderOut(nil)
            return
        }
        if panel.frame != content.frame {
            panel.setFrame(content.frame, display: false)
        }
        let level = OverlayPanel.level(aboveWindowLayer: content.windowLayer)
        if panel.level != level {
            panel.level = level
        }
        icons.preload(IconCache.keys(for: content))
        let view = OverlayView(content: content, icons: icons, showsBuilds: drawsBuilds)
        if let host {
            host.rootView = view
        } else {
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            panel.contentView = host
            self.host = host
        }
        if !offscreen {
            panel.orderFrontRegardless()
        }
    }
}

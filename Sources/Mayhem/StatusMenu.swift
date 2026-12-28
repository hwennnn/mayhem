import AppKit

/// The menu bar item. The menu is rebuilt from the model each time it opens, so it costs nothing while closed.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let model: AppModel
    private let openWindow: () -> Void
    private let item: NSStatusItem
    private let menu = NSMenu()

    init(model: AppModel, openWindow: @escaping () -> Void) {
        self.model = model
        self.openWindow = openWindow
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()
        item.button?.title = "M"
        item.button?.setAccessibilityLabel("Mayhem")
        menu.autoenablesItems = false
        menu.delegate = self
        item.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        model.refreshPermission()
        let state = model.state
        menu.removeAllItems()

        let status = NSMenuItem(title: StatusLine.text(for: state), action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        menu.addItem(.separator())

        add("Open Mayhem", #selector(showWindow))
        add(state.overlayHidden ? "Show overlay" : "Hide overlay", #selector(toggleOverlay))
        add("Read cards now", #selector(readNow)).isEnabled = state.snapshot != nil
        add("Demo mode", #selector(toggleDemo)).state = state.simulation ? .on : .off
        add("Copy Diagnostics", #selector(copyDiagnostics))

        if state.permission == .missing {
            menu.addItem(.separator())
            add("Screen Recording permission needed", #selector(requestPermission))
            let hint = NSMenuItem(title: Readiness.restartHint, action: nil, keyEquivalent: "")
            hint.isEnabled = false
            menu.addItem(hint)
        }
        menu.addItem(.separator())
        add("Quit", #selector(quit))
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func showWindow() { openWindow() }
    @objc private func toggleOverlay() { model.toggleOverlay() }
    @objc private func readNow() { model.readNow() }
    @objc private func toggleDemo() { model.setDemo(!model.state.simulation) }
    @objc private func copyDiagnostics() { model.copyDiagnostics() }
    @objc private func requestPermission() { model.requestPermission() }
    @objc private func quit() { NSApp.terminate(nil) }
}

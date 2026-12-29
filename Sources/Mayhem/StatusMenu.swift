import AppKit
import MayhemCore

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
        add("Infer card clicks (experimental)", #selector(toggleInference)).state = state.inferClicks ? .on : .off
        if let snapshot = state.snapshot, GameModeKind(gameMode: snapshot.gameMode).offersAugments,
           model.store.championName(of: snapshot).flatMap(model.store.champion(named:)) != nil {
            let root = NSMenuItem(title: "Confirmed picks (\(state.confirmed.count))", action: nil, keyEquivalent: "")
            let choices = NSMenu()
            root.submenu = choices
            menu.addItem(root)
            let all = model.store.augments.filter { !$0.name.isEmpty }.sorted { $0.name < $1.name }
            if !state.inferred.isEmpty {
                let guesses = NSMenuItem(title: "Inferred picks (\(state.inferred.count))", action: nil, keyEquivalent: "")
                let corrections = NSMenu()
                for augment in all where state.inferred.contains(augment.id) {
                    let remove = corrections.addItem(withTitle: "Remove " + augment.name, action: #selector(reject(_:)), keyEquivalent: "")
                    let confirm = corrections.addItem(withTitle: "Confirm " + augment.name, action: #selector(confirmInference(_:)), keyEquivalent: "")
                    for row in [remove, confirm] {
                        row.target = self
                        row.representedObject = (model.pickSession, augment.id)
                    }
                }
                guesses.submenu = corrections
                menu.addItem(guesses)
            }
            func choice(_ augment: Augment, in list: NSMenu) {
                let row = list.addItem(withTitle: augment.name, action: #selector(togglePick(_:)), keyEquivalent: "")
                row.target = self
                row.representedObject = (model.pickSession, augment.id)
                row.state = state.confirmed.contains(augment.id) ? .on : .off
            }
            for augment in all where state.confirmed.contains(augment.id) || state.recent.contains(augment.id) {
                choice(augment, in: choices)
            }
            if choices.numberOfItems > 0 { choices.addItem(.separator()) }
            let more = NSMenuItem(title: "All augments", action: nil, keyEquivalent: "")
            let catalog = NSMenu()
            for augment in all { choice(augment, in: catalog) }
            more.submenu = catalog
            choices.addItem(more)
        }
        add(ChampionTiers.attribution, #selector(openSource))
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

    @objc private func toggleInference() { model.setClickInference(!model.state.inferClicks) }

    @objc private func confirmInference(_ sender: NSMenuItem) {
        guard let (session, id) = sender.representedObject as? (UUID, String),
              model.state.inferred.contains(id) else { return }
        model.togglePick(id, session: session)
    }

    @objc private func reject(_ sender: NSMenuItem) {
        guard let (session, id) = sender.representedObject as? (UUID, String) else { return }
        model.rejectInference(id, session: session)
    }

    @objc private func togglePick(_ sender: NSMenuItem) {
        guard let (session, id) = sender.representedObject as? (UUID, String) else { return }
        model.togglePick(id, session: session)
    }

    @objc private func openSource() { NSWorkspace.shared.open(ChampionTiers.siteURL) }
    @objc private func showWindow() { openWindow() }
    @objc private func toggleOverlay() { model.toggleOverlay() }
    @objc private func readNow() { model.readNow() }
    @objc private func toggleDemo() { model.setDemo(!model.state.simulation) }
    @objc private func copyDiagnostics() { model.copyDiagnostics() }
    @objc private func requestPermission() { model.requestPermission() }
    @objc private func quit() { NSApp.terminate(nil) }
}

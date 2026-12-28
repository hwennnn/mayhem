import AppKit
import MayhemCore
import SwiftUI

enum MainSection: String, CaseIterable, Identifiable {
    case play = "Play"
    case champions = "Champions"
    case setup = "Setup"

    var id: String { rawValue }
}

/// The "Mayhem" window: Play, Champions and Setup.
@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    static let defaultSize = CGSize(width: 600, height: 460)
    static let minimumSize = CGSize(width: 520, height: 400)

    private let model: AppModel
    private let checker: ReadinessChecker
    private let tiers: TierSource
    private let lobby: LobbyWatcher?
    private var window: NSWindow?
    private var timer: Timer?

    init(model: AppModel, checker: ReadinessChecker, tiers: TierSource, lobby: LobbyWatcher? = nil) {
        self.model = model
        self.checker = checker
        self.tiers = tiers
        self.lobby = lobby
    }

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: CGRect(origin: .zero, size: Self.defaultSize),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
            )
            window.title = "Mayhem"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentMinSize = Self.minimumSize
            window.contentView = NSHostingView(rootView: MainView(model: model, checker: checker, tiers: tiers, lobby: lobby))
            window.center()
            window.setFrameAutosaveName("MayhemMainWindow")
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)

        checker.refresh()
        Task { await checker.runTests(includeOverlay: false) }
        if timer == nil {
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.checker.refresh() }
            }
            timer.tolerance = 0.5
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        }
    }

    func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
    }
}

/// One type scale for the window: three sizes, two weights.
private enum WindowType {
    static let title = Font.system(size: 22, weight: .semibold)
    static let body = Font.system(size: 13)
    static let bodyStrong = Font.system(size: 13, weight: .semibold)
    static let caption = Font.system(size: 11)
    static let captionStrong = Font.system(size: 11, weight: .semibold)
}

struct MainView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var checker: ReadinessChecker
    let tiers: TierSource
    var lobby: LobbyWatcher?
    @State var section = MainSection.play
    /// Preselects a champion; the screenshot flag uses it.
    var initialChampion: String?
    /// Goes up when fresh tier labels arrive, so the list reads them again.
    @State private var tierRevision = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("Section", selection: $section) {
                ForEach(MainSection.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 280)
            .padding(.top, 16)
            .padding(.bottom, 8)

            Group {
                switch section {
                case .play:
                    PlayView(model: model, checker: checker, tiers: tiers)
                case .champions:
                    ChampionsView(store: model.store, icons: model.icons, tiers: tiers, selected: initialChampion)
                        .id(tierRevision)
                case .setup:
                    SetupView(model: model, checker: checker, lobby: lobby)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: MainWindowController.minimumSize.width, minHeight: MainWindowController.minimumSize.height)
        .task {
            let before = tiers.patch
            await tiers.refreshIfNeeded()
            if tiers.patch != before { tierRevision += 1 }
        }
    }
}

// MARK: Play

private struct PlayView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var checker: ReadinessChecker
    let tiers: TierSource

    var body: some View {
        let status = PlayStatus.make(state: model.state, league: checker.input.league)
        let tips = RerollTips.shown(model.store.rerollTips)
        VStack(alignment: .leading, spacing: 0) {
            Text(status.sentence)
                .font(WindowType.title)
                .fixedSize(horizontal: false, vertical: true)
            Text(status.detail)
                .font(WindowType.body)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
            Button(status.action.title) { run(status.action) }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 24)

            if !tips.isEmpty {
                Text("How rerolls work")
                    .font(WindowType.bodyStrong)
                    .padding(.top, 32)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(tips, id: \.self) { tip in
                        Text(tip)
                            .font(WindowType.body)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 8)
            }

            Spacer(minLength: 16)
            Text(credits)
                .font(WindowType.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: 440, alignment: .leading)
        .padding(.horizontal, 32)
        .padding(.top, 24)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var credits: String {
        "Notes for patch \(model.store.patch). Icons from Riot Data Dragon. Champion tiers from AramMeta."
    }

    private func run(_ action: PlayStatus.Action) {
        switch action {
        case .grantScreenRecording: model.requestPermission()
        case .tryDemo: model.setDemo(true)
        case .stopDemo: model.setDemo(false)
        }
        checker.refresh()
    }
}

// MARK: Champions

private struct ChampionsView: View {
    let store: ContentStore
    @ObservedObject var icons: IconCache
    let tiers: TierSource
    @State var selected: String?
    @State private var search = ""

    var body: some View {
        let rows = ChampionRow.all(store: store, tiers: tiers)
        let shown = ChampionRow.filter(rows, search: search)
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                TextField("Search champions", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(shown) { row in
                            listRow(row)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                if shown.isEmpty {
                    Text("No champion matches \u{201C}\(search)\u{201D}.")
                        .font(WindowType.body)
                        .foregroundStyle(.secondary)
                        .padding(16)
                        .frame(maxHeight: .infinity, alignment: .top)
                }
            }
            .frame(width: 264)
            Divider()
            detail(rows.first { $0.id == selected })
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private func listRow(_ row: ChampionRow) -> some View {
        Button {
            selected = row.id
        } label: {
            HStack(spacing: 8) {
                IconSquare(image: icons.image(.champion(row.id)), name: row.name, size: 24, corner: 12, onDark: false)
                Text(row.name)
                    .font(WindowType.body)
                    .lineLimit(1)
                Spacer(minLength: 4)
                TierBadgeView(label: row.tier)
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(selected == row.id ? Color.primary.opacity(0.1) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(row.name), \(TierBadge.text(row.tier))")
    }

    @ViewBuilder
    private func detail(_ row: ChampionRow?) -> some View {
        if let row {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    IconSquare(image: icons.image(.champion(row.id)), name: row.name, size: 40, corner: 20, onDark: false)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.name).font(WindowType.title)
                        Text([row.role, TierBadge.text(row.tier)].compactMap { $0 }.joined(separator: " \u{00B7} "))
                            .font(WindowType.body)
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                }

                if row.builds.isEmpty {
                    Text("No build notes for \(row.name) yet.")
                        .font(WindowType.body)
                        .foregroundStyle(.secondary)
                        .padding(.top, 24)
                }
                ForEach(row.builds, id: \.name) { build in
                    VStack(alignment: .leading, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(build.name).font(WindowType.bodyStrong)
                            Text(build.reason)
                                .font(WindowType.body)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 4) {
                            ForEach(Array(build.items.enumerated()), id: \.offset) { _, item in
                                IconSquare(image: icons.image(item.id.map(IconCache.Key.item)), name: item.name, size: 32, corner: 3, onDark: false)
                                    .help(item.name)
                            }
                        }
                    }
                    .padding(.top, 24)
                }

                Spacer(minLength: 16)
                HStack(spacing: 4) {
                    Link(ChampionTiers.attribution, destination: tiers.championURL(for: row.id))
                    Text("\u{00B7} " + LobbyContent.footnote(tiersPatch: tiers.patch))
                        .foregroundStyle(.tertiary)
                }
                .font(WindowType.caption)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 16)
        } else {
            Text("Choose a champion to see its build paths.")
                .font(WindowType.body)
                .foregroundStyle(.secondary)
                .padding(24)
        }
    }
}

/// The tier label in a fixed-width badge, so tiers read as a column. Weight and opacity only, no colour.
struct TierBadgeView: View {
    let label: TierLabel
    var onDark = false

    var body: some View {
        let emphasis = TierBadge.emphasis(label)
        Text(TierBadge.text(label))
            .font(emphasis == .strong ? WindowType.captionStrong : WindowType.caption)
            .foregroundStyle((onDark ? Color.white : Color.primary).opacity(emphasis == .strong ? 1 : (emphasis == .normal ? 0.75 : 0.5)))
            .frame(width: TierBadge.width, height: 18)
            .background(
                RoundedRectangle(cornerRadius: 4)
                    .fill((onDark ? Color.white : Color.primary).opacity(emphasis == .strong ? 0.16 : 0.07))
            )
    }
}

// MARK: Setup

private struct SetupView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var checker: ReadinessChecker
    var lobby: LobbyWatcher?
    @State private var copied = false
    @State private var backdrop = Stage.Backdrop.busy

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(checker.items) { item in
                        row(item)
                    }
                }

                Divider().padding(.vertical, 16)

                HStack(spacing: 8) {
                    Button("Run Overlay Test") { Task { await checker.testOverlay() } }
                        .disabled(model.state.simulation)
                    Button(copied ? "Copied" : "Copy Diagnostics") {
                        model.copyDiagnostics()
                        copied = true
                    }
                    Spacer()
                    Picker("Demo backdrop", selection: $backdrop) {
                        ForEach(Stage.Backdrop.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .fixedSize()
                    .onChange(of: backdrop) { _, value in model.demoBackdrop = value }
                }
                if let lobby {
                    LobbySettings(lobby: lobby, gameDemo: model.state.simulation)
                        .padding(.top, 16)
                }
                Text("Diagnostics hold states, sizes and timings only. Nothing read from the screen is kept.")
                    .font(WindowType.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
            .padding(.horizontal, 32)
            .padding(.top, 16)
            .padding(.bottom, 16)
        }
    }

    private func row(_ item: ReadinessItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: symbol(item.state))
                .font(WindowType.body)
                .foregroundStyle(item.state == .failed ? Color.primary : Color.secondary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(WindowType.bodyStrong)
                Text(item.detail)
                    .font(WindowType.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if item.kind == .permission, item.state == .failed {
                Button("Open Settings") { model.requestPermission() }
            }
        }
    }

    private func symbol(_ state: CheckState) -> String {
        switch state {
        case .ok: return "checkmark.circle"
        case .waiting: return "clock"
        case .notRun: return "circle.dashed"
        case .failed: return "exclamationmark.triangle"
        }
    }
}

/// Champion select: the switch for the tier list, and a drawn lobby to try it on.
private struct LobbySettings: View {
    @ObservedObject var lobby: LobbyWatcher
    let gameDemo: Bool

    var body: some View {
        HStack(spacing: 8) {
            Toggle("Show tiers in champion select", isOn: $lobby.enabled)
            Spacer()
            Button(lobby.demo ? "Hide Demo Lobby" : "Show Demo Lobby") { lobby.setDemo(!lobby.demo) }
                .disabled(gameDemo || !lobby.enabled)
        }
    }
}

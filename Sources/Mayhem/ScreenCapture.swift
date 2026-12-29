import AppKit
import CoreGraphics
import MayhemCore
import ScreenCaptureKit

/// Where the game window is: frame in AppKit screen coordinates, window layer, and window id.
struct WindowPlace: Equatable {
    var frame: CGRect
    var layer: Int
    var windowID: CGWindowID
}

/// One frame of the game window. It only ever lives in memory.
struct CapturedFrame: @unchecked Sendable {
    let image: CGImage
    let info: CaptureInfo
    var titleCamera: TitleCamera?
}

enum CaptureOutcome: @unchecked Sendable {
    case frame(CapturedFrame)
    case failed(FailureReason)
}

/// Where frames come from: the real game, or a drawn stage in demo and rehearsal.
@MainActor
protocol GameSource: AnyObject {
    /// True when capturing needs the Screen Recording permission.
    var needsPermission: Bool { get }
    /// True when the game is the frontmost app. Nothing is read or shown otherwise.
    var isFront: Bool { get }
    /// The game window, or nil when it is not on screen.
    func place() -> WindowPlace?
    func capture(_ place: WindowPlace) async -> CaptureOutcome
}

extension GameSource {
    /// ScreenCaptureKit can fail to start a snapshot even with a valid window. Retry once,
    /// only while the same window is still eligible. Other errors follow the normal schedule.
    func captureWithRetry(_ target: WindowPlace, eligible: () -> Bool) async -> CaptureOutcome {
        let first = await capture(target)
        guard case .failed(.captureFailed(SCStreamError.Code.internalError.rawValue)) = first else { return first }
        try? await Task.sleep(for: .milliseconds(120))
        guard !Task.isCancelled, eligible(), isFront, place() == target,
              !needsPermission || ScreenCapture.permission == .granted else { return first }
        return await capture(target)
    }
}

enum GameApp {
    static let gameBundleID = "com.riotgames.leagueoflegends.gameclient"
    static let clientBundlePrefix = "com.riotgames.leagueoflegends.leagueclient"
    static let gameName = "League of Legends"
    static let minimumWindow = CGSize(width: 320, height: 240)

    /// Bundle ids are compared without case: the game's shows up both ways.
    static func isClient(bundleID: String?) -> Bool {
        (bundleID ?? "").lowercased().hasPrefix(clientBundlePrefix)
    }

    /// The launcher shares the game's name, so it is ruled out by bundle id first.
    static func isGame(bundleID: String?, name: String?) -> Bool {
        if isClient(bundleID: bundleID) { return false }
        return (bundleID ?? "").lowercased() == gameBundleID || name == gameName
    }

    /// Index of the largest window that is big enough to be the game.
    static func pickWindow(sizes: [CGSize]) -> Int? {
        sizes.indices
            .filter { sizes[$0].width >= minimumWindow.width && sizes[$0].height >= minimumWindow.height }
            .max { sizes[$0].width * sizes[$0].height < sizes[$1].width * sizes[$1].height }
    }

    static func running(_ applications: [NSRunningApplication] = NSWorkspace.shared.runningApplications) -> (game: NSRunningApplication?, clientOpen: Bool) {
        (
            applications.first { isGame(bundleID: $0.bundleIdentifier, name: $0.localizedName) },
            applications.contains { isClient(bundleID: $0.bundleIdentifier) }
        )
    }
}

enum ScreenCapture {
    static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

    static var permission: ScreenPermission {
        CGPreflightScreenCaptureAccess() ? .granted : .missing
    }

    /// Only ever called from a button the user pressed.
    static func requestPermission() {
        CGRequestScreenCaptureAccess()
        NSWorkspace.shared.open(settingsURL)
    }

    /// The on-screen windows of one process. Window bounds and layers need no permission.
    static func place(ofProcess pid: pid_t) -> WindowPlace? {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]],
              let primaryHeight = NSScreen.screens.first?.frame.height
        else { return nil }
        let windows = list.compactMap { entry -> (CGWindowID, Int, CGRect)? in
            guard (entry[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == pid,
                  let id = entry[kCGWindowNumber as String] as? Int,
                  let bounds = entry[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds)
            else { return nil }
            return (CGWindowID(id), entry[kCGWindowLayer as String] as? Int ?? 0, frame)
        }
        guard let index = GameApp.pickWindow(sizes: windows.map(\.2.size)) else { return nil }
        return WindowPlace(
            frame: ScreenGeometry.appKitFrame(fromTopLeft: windows[index].2, primaryScreenHeight: primaryHeight),
            layer: windows[index].1,
            windowID: windows[index].0
        )
    }

    /// Captures exactly one window, and nothing else on the screen. Callers check `permission` first so this never prompts.
    static func capture(_ place: WindowPlace) async -> CaptureOutcome {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        } catch {
            return .failed(.captureFailed((error as NSError).code))
        }
        guard let window = content.windows.first(where: { $0.windowID == place.windowID }) else {
            return .failed(.noWindow)
        }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let size = ScreenGeometry.captureSize(window: place.frame.size)
        let configuration = SCStreamConfiguration()
        configuration.width = size.width
        configuration.height = size.height
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        do {
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            return .frame(CapturedFrame(image: image, info: CaptureInfo(
                windowSize: place.frame.size, pixelWidth: image.width, pixelHeight: image.height,
                scale: Double(ScreenGeometry.captureScale(window: place.frame.size)), real: true
            ), titleCamera: TitleCamera(filter: filter)))
        } catch {
            return .failed(.captureFailed((error as NSError).code))
        }
    }
}

/// The real game: found by bundle id, read only while it is the frontmost app.
@MainActor
final class LiveGameSource: GameSource {
    let needsPermission = true

    private var game: NSRunningApplication? {
        GameApp.running().game
    }

    var isFront: Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        return GameApp.isGame(bundleID: front.bundleIdentifier, name: front.localizedName)
    }

    func place() -> WindowPlace? {
        game.flatMap { ScreenCapture.place(ofProcess: $0.processIdentifier) }
    }

    func capture(_ place: WindowPlace) async -> CaptureOutcome {
        await ScreenCapture.capture(place)
    }
}

import AppKit
import CoreImage
import MayhemCore

/// A plain window that draws a mock of the game with Core's `MockPicker`. Demo mode and the
/// rehearsal use it in place of the game window, so the whole path runs without League.
@MainActor
final class Stage {
    nonisolated static let demoNames = ["Jeweled Gauntlet", "Eureka", "Mystic Punch"]
    nonisolated static let demoSnapshot = GameSnapshot(
        gameMode: "SIMULATION", gameTime: 0, championName: "Ahri", rawChampionName: "", level: 3, items: ["Rabadon's Deathcap"]
    )
    nonisolated static let defaultSize = CGSize(width: 1280, height: 720)

    /// What the mock is shown over. `calm` is what people see in demo mode. The others are for checking
    /// the notes: `busy` is the noisy stress field the reader tests use, `dark` dims it and `light` inverts it.
    enum Backdrop: String, CaseIterable {
        case calm, busy, dark, light

        var mock: MockBackdrop { self == .calm ? .calm : .stress }
    }

    let window: NSWindow
    let offscreen: Bool
    var backdrop: Backdrop {
        didSet { redraw() }
    }
    /// The script's stand-in for "the game is the frontmost app".
    var front = true
    private(set) var scene: MockPicker.Scene
    private let view = NSImageView()

    /// `offscreen` builds the window without showing it; the screenshot flag and self-test use that.
    init(scene: MockPicker.Scene = .picker(names: Stage.demoNames), offscreen: Bool = false, backdrop: Backdrop = .calm) {
        self.scene = scene
        self.offscreen = offscreen
        self.backdrop = backdrop
        // A panel that never activates the app: clicking the stage must not bring Mayhem forward.
        window = StagePanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        (window as? NSPanel)?.hidesOnDeactivate = false
        window.title = "Mayhem demo"
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.backgroundColor = .black
        window.animationBehavior = .none
        view.imageScaling = .scaleAxesIndependently
        window.contentView = view

        let size = offscreen ? Self.defaultSize : (fitting(Self.defaultSize) ?? Self.shrunk(Self.defaultSize, into: Self.screen))
        window.setFrame(Self.centred(size), display: false)
        redraw()
        if !offscreen {
            window.orderFrontRegardless()
        }
    }

    private static var screen: CGRect {
        NSScreen.main?.visibleFrame ?? CGRect(origin: .zero, size: defaultSize)
    }

    private static func centred(_ size: CGSize) -> CGRect {
        CGRect(x: (screen.midX - size.width / 2).rounded(), y: (screen.midY - size.height / 2).rounded(), width: size.width, height: size.height)
    }

    private static func shrunk(_ size: CGSize, into screen: CGRect) -> CGSize {
        let scale = min(1, screen.width / size.width, screen.height / size.height)
        return CGSize(width: (size.width * scale).rounded(.down), height: (size.height * scale).rounded(.down))
    }

    /// The size itself when the main screen can show it, otherwise nil.
    func fitting(_ size: CGSize) -> CGSize? {
        size.width <= Self.screen.width && size.height <= Self.screen.height ? size : nil
    }

    func show(_ scene: MockPicker.Scene) {
        self.scene = scene
        redraw()
    }

    /// Returns false when the screen is too small for the size.
    func resize(to size: CGSize) -> Bool {
        guard offscreen || fitting(size) != nil else { return false }
        window.setFrame(Self.centred(size), display: false)
        redraw()
        return true
    }

    func move(by offset: CGSize) {
        window.setFrameOrigin(CGPoint(x: window.frame.minX + offset.width, y: window.frame.minY + offset.height))
    }

    /// The stage's picture, drawn in memory at capture scale.
    func render() -> CapturedFrame {
        let size = window.frame.size
        let scale = ScreenGeometry.captureScale(window: size)
        let image = MockPicker.render(scene, size: size, scale: scale, backdrop: backdrop.mock)
        return CapturedFrame(image: image, info: CaptureInfo(
            windowSize: size, pixelWidth: image.width, pixelHeight: image.height, scale: Double(scale), real: false
        ))
    }

    private func redraw() {
        let size = window.frame.size
        view.frame = CGRect(origin: .zero, size: size)
        let image = Self.apply(backdrop, to: MockPicker.render(scene, size: size, scale: window.backingScaleFactor, backdrop: backdrop.mock))
        view.image = NSImage(cgImage: image, size: size)
        window.displayIfNeeded()
    }

    private static func apply(_ backdrop: Backdrop, to image: CGImage) -> CGImage {
        let input = CIImage(cgImage: image)
        let output: CIImage
        switch backdrop {
        case .calm, .busy:
            return image
        case .light:
            output = input.applyingFilter("CIColorInvert")
        case .dark:
            output = input.applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.04, kCIInputContrastKey: 0.5])
        }
        return CIContext().createCGImage(output, from: input.extent) ?? image
    }

    func close() {
        window.orderOut(nil)
        window.close()
    }
}

private final class StagePanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Frames from the stage. With `realCapture` the stage window is captured through
/// ScreenCaptureKit like the game would be; otherwise its picture is drawn in memory.
@MainActor
final class StageSource: GameSource {
    let stage: Stage
    let realCapture: Bool

    init(stage: Stage, realCapture: Bool) {
        self.stage = stage
        self.realCapture = realCapture
    }

    var needsPermission: Bool { realCapture }

    var isFront: Bool {
        stage.front && (stage.offscreen || (stage.window.isVisible && stage.window.isOnActiveSpace))
    }

    func place() -> WindowPlace? {
        WindowPlace(frame: stage.window.frame, layer: stage.window.level.rawValue, windowID: CGWindowID(stage.window.windowNumber))
    }

    func capture(_ place: WindowPlace) async -> CaptureOutcome {
        realCapture ? await ScreenCapture.capture(place) : .frame(stage.render())
    }
}

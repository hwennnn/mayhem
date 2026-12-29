import CoreGraphics
import Foundation

/// A coarse brightness picture of one card's title area. Two prints of the same pixels are equal;
/// a title that vanished or was replaced changes several cells at once. It holds no readable image.
public struct SlotPrint: Equatable, Sendable {
    static let columns = 48
    static let rows = 12
    /// A cell counts as changed when its brightness moved by more than this (of 255).
    static let cellDelta = 24
    /// This many changed cells means the title area shows something else.
    static let changedCells = 4

    let cells: [UInt8]

    init(cells: [UInt8]) {
        self.cells = cells
    }

    /// The title area of one slot, as fractions of the window: the slot's column across, the title band down.
    static func region(slot: Int, layout: WexiSlots.Layout = .three) -> CGRect {
        let half: CGFloat = layout.count > 3 ? 0.09 : 0.105
        let band = WexiSlots.titleBand
        return CGRect(x: layout.centres[slot] - half, y: band.minY, width: 2 * half, height: band.height)
    }

    public static func prints(of image: CGImage, count: Int = WexiSlots.count, croppedBand: Bool = false) -> [SlotPrint?] {
        let layout = WexiSlots.Layout.of(count: count)
        return (0..<layout.count).map { make(image, slot: $0, layout: layout, croppedBand: croppedBand) }
    }

    static func make(_ image: CGImage, slot: Int, layout: WexiSlots.Layout = .three, croppedBand: Bool = false) -> SlotPrint? {
        var region = region(slot: slot, layout: layout)
        if croppedBand {
            region.origin.y = 0
            region.size.height = 1
        }
        let pixels = CGRect(
            x: (region.minX * CGFloat(image.width)).rounded(), y: (region.minY * CGFloat(image.height)).rounded(),
            width: (region.width * CGFloat(image.width)).rounded(), height: (region.height * CGFloat(image.height)).rounded()
        )
        guard let cropped = image.cropping(to: pixels) else { return nil }
        var cells = [UInt8](repeating: 0, count: columns * rows)
        let drawn: Bool = cells.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: columns, height: rows, bitsPerComponent: 8, bytesPerRow: columns,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: columns, height: rows))
            return true
        }
        return drawn ? SlotPrint(cells: cells) : nil
    }

    /// Uniform covers and black frames are not evidence of a return to gameplay.
    public var hasContrast: Bool {
        Int(cells.max() ?? 0) - Int(cells.min() ?? 0) >= Self.cellDelta
    }

    /// True when enough cells moved that the title area cannot be showing the same thing.
    public func differs(from other: SlotPrint) -> Bool {
        guard cells.count == other.cells.count else { return true }
        var changed = 0
        for index in cells.indices where abs(Int(cells[index]) - Int(other.cells[index])) > Self.cellDelta {
            changed += 1
            if changed >= Self.changedCells { return true }
        }
        return false
    }
}

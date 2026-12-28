import CoreGraphics
import Foundation

/// Recognises the bench in champion select. The client draws benched champions as pictures without names, so they
/// are matched against the champion icons the app already shows. Screen pixels only, as everywhere else.
public enum BenchReader {
    public static let slots = 10
    /// A picture's likeness to an icon runs from -1 to 1. In a real lobby the right champion scored 0.96 or more and the
    /// next best 0.65 or less.
    public static let minimumLikeness: Float = 0.8
    public static let minimumLead: Float = 0.12
    /// An empty slot is a flat dark square; a portrait is not.
    public static let minimumContrast: Float = 20
    static let side = 12

    /// Where slot `index` sits in the client window, as fractions. Measured in a real lobby; the client lays
    /// itself out the same at every size.
    public static func slotRect(_ index: Int) -> CGRect {
        CGRect(x: 0.2744 + 0.0459 * CGFloat(index), y: 0.013, width: 0.0377, height: 0.068)
    }

    public struct Print: Equatable, Sendable {
        let values: [Float]
        let contrast: Float

        func likeness(to other: Print) -> Float {
            zip(values, other.values).reduce(0) { $0 + $1.0 * $1.1 }
        }
    }

    /// A champion icon as a print. The outer ring is left out: the client frames its portraits.
    public static func print(ofIcon icon: CGImage) -> Print? {
        print(of: icon, in: CGRect(x: 0, y: 0, width: 1, height: 1), inset: 0.12)
    }

    /// The middle of `rect` (fractions of the image) shrunk to a few pixels, with its average removed and its
    /// length set to one, so brightness and contrast changes between the client and the icon do not matter.
    static func print(of image: CGImage, in rect: CGRect, inset: CGFloat) -> Print? {
        let width = CGFloat(image.width)
        let height = CGFloat(image.height)
        let inner = rect.insetBy(dx: rect.width * inset, dy: rect.height * inset)
        let pixels = CGRect(x: inner.minX * width, y: inner.minY * height, width: inner.width * width, height: inner.height * height).integral
        guard pixels.width >= 4, pixels.height >= 4, let cropped = image.cropping(to: pixels) else { return nil }
        var buffer = [UInt8](repeating: 0, count: side * side * 4)
        let drawn: Bool = buffer.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return false }
            context.interpolationQuality = .medium
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        var values: [Float] = []
        values.reserveCapacity(side * side * 3)
        for pixel in 0..<(side * side) {
            for channel in 0..<3 { values.append(Float(buffer[pixel * 4 + channel])) }
        }
        let mean: Float = values.reduce(0, +) / Float(values.count)
        values = values.map { $0 - mean }
        let length: Float = values.reduce(0) { $0 + $1 * $1 }.squareRoot()
        let contrast: Float = length / Float(values.count).squareRoot()
        guard length > 0 else { return Print(values: values, contrast: 0) }
        return Print(values: values.map { $0 / length }, contrast: contrast)
    }

    /// The champions on the bench of a capture of the client window, left to right. A slot is named only when one
    /// icon is clearly the likeness and no other comes close; anything less is left out.
    public static func read(_ image: CGImage, icons: [String: Print]) -> [ReadChampion] {
        var found: [ReadChampion] = []
        for index in 0..<slots {
            let rect = slotRect(index)
            guard let seen = print(of: image, in: rect, inset: 0.08), seen.contrast >= minimumContrast else { continue }
            var best: (id: String, likeness: Float)?
            var second: Float = -1
            for (id, icon) in icons {
                let likeness = seen.likeness(to: icon)
                if likeness > (best?.likeness ?? -1) {
                    second = best?.likeness ?? -1
                    best = (id, likeness)
                } else if likeness > second {
                    second = likeness
                }
            }
            guard let best, best.likeness >= minimumLikeness, best.likeness - second >= minimumLead,
                  !found.contains(where: { $0.championID == best.id })
            else { continue }
            found.append(ReadChampion(championID: best.id, box: rect))
        }
        return found
    }
}

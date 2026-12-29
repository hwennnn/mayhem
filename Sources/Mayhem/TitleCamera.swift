import CoreMedia
import MayhemCore
import ScreenCaptureKit

/// Reuse the filter of the exact OCR window. One shot per down edge, no stream.
struct TitleCamera {
    let filter: SCContentFilter

    struct Sample {
        let presented: TimeInterval
        let prints: [SlotPrint?]
    }

    func snapshot(place: WindowPlace, count: Int) async -> Sample? {
        let size = ScreenGeometry.captureSize(window: place.frame.size)
        let config = SCStreamConfiguration()
        let band = WexiSlots.titleBand
        config.width = size.width
        config.height = size.height
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        config.pixelFormat = kCVPixelFormatType_32BGRA
        let requested = ProcessInfo.processInfo.systemUptime
        guard !Task.isCancelled,
              let sample = try? await SCScreenshotManager.captureSampleBuffer(contentFilter: filter, configuration: config),
              !Task.isCancelled, let buffer = sample.imageBuffer else { return nil }
        let presented = sample.presentationTimeStamp.seconds
        let now = ProcessInfo.processInfo.systemUptime
        guard presented >= requested, presented <= now, now - requested <= 0.15,
              CVPixelBufferGetWidth(buffer) == size.width, CVPixelBufferGetHeight(buffer) == config.height,
              CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        // A sourceRect changes the compositor's resampling grid. Use exactly
        // the OCR dimensions but bind only the title rows, with no full copy.
        let start = Int((CGFloat(size.height) * band.minY).rounded())
        let rows = Int((CGFloat(size.height) * band.height).rounded())
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        guard start + rows <= size.height, let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytes = base.advanced(by: start * stride)
        guard let context = CGContext(data: bytes, width: size.width, height: rows, bitsPerComponent: 8,
                                      bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue),
              let image = context.makeImage() else { return nil }
        return Sample(presented: presented, prints: SlotPrint.prints(of: image, count: count, croppedBand: true))
    }
}

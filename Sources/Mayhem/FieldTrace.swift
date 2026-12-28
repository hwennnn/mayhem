import Foundation
import MayhemCore

/// The opt-in field trace, for working out why a real picker was or was not read.
///
/// Off unless the app is started with MAYHEM_TRACE=1. Unlike the diagnostics log it holds text read from the
/// card area of the game window, so it is never copied by Copy Diagnostics and never leaves this Mac.
/// It holds no pictures. One JSON object per line in ~/Library/Logs/Mayhem/trace.jsonl.
final class FieldTrace: @unchecked Sendable {
    static let fileLimit = 32 * 1024 * 1024

    static let shared: FieldTrace? = {
        guard ProcessInfo.processInfo.environment["MAYHEM_TRACE"] == "1",
              let file = AppDiagnostics.logFile?.deletingLastPathComponent().appendingPathComponent("trace.jsonl")
        else { return nil }
        return FieldTrace(file: file)
    }()

    private let file: URL
    private let lock = NSLock()
    private let formatter = ISO8601DateFormatter()
    private var written = 0

    init(file: URL) {
        self.file = file
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        written = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int) ?? 0
    }

    func write(_ kind: String, _ fields: [String: Any]) {
        var object = fields
        object["kind"] = kind
        lock.lock()
        defer { lock.unlock() }
        object["at"] = formatter.string(from: Date())
        guard written < Self.fileLimit,
              var data = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        else { return }
        data.append(0x0A)
        if let handle = try? FileHandle(forWritingTo: file) {
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
            try? handle.close()
        } else {
            try? data.write(to: file)
        }
        written += data.count
    }

    static func fields(_ trace: ReadTrace) -> [String: Any] {
        func lines(_ lines: [TracedLine]) -> [[String: Any]] {
            lines.map { line in
                let box: [Double] = [line.box.minX, line.box.minY, line.box.width, line.box.height].map { (Double($0) * 10000).rounded() / 10000 }
                return ["text": line.text, "box": box, "confidence": (Double(line.confidence) * 100).rounded() / 100, "heading": line.heading]
            }
        }
        return [
            "lines": lines(trace.lines), "rowLines": lines(trace.rowLines), "totalLines": trace.totalLines,
            "heading": trace.headingVisible, "slots": trace.slots, "secondLooks": trace.secondLooks,
        ]
    }
}

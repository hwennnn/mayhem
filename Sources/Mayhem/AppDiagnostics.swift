import Foundation
import MayhemCore

enum AppDiagnostics {
    /// ~/Library/Logs/Mayhem/mayhem.log. The log holds states, sizes and timings only:
    /// nothing read from the screen, no names, no paths.
    static func fileLog() -> DiagnosticsLog {
        if let folder = logFile?.deletingLastPathComponent() {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return DiagnosticsLog(file: logFile)
    }

    static var logFile: URL? {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Logs/Mayhem", isDirectory: true)
            .appendingPathComponent("mayhem.log")
    }

    static func recordVersions(in log: DiagnosticsLog, contentPatch: String?) {
        let app = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap { DiagnosticVersion($0) }
        log.record(.versions(
            app: app, contentPatch: contentPatch.flatMap { DiagnosticVersion($0) },
            os: DiagnosticVersion(ProcessInfo.processInfo.operatingSystemVersion)
        ))
    }
}

/// `--diagnostics`: the newest session in the log file, as the same lines Copy Diagnostics gives.
enum DiagnosticsDump {
    static let headerPrefix = "Mayhem diagnostics, launched"
    static let maxLines = DiagnosticsLog.capacity + 1

    struct Report: Codable, Equatable {
        var schema = 1
        var events: [String]
    }

    /// The lines from the last launch header on. Without a log there is one line that says so.
    static func lastSession(in text: String?) -> [String] {
        let lines: [String] = (text ?? "").split(separator: "\n").map(String.init)
        guard let start = lines.lastIndex(where: { $0.hasPrefix(headerPrefix) }) else {
            return ["Mayhem diagnostics: nothing recorded yet"]
        }
        let session: [String] = Array(lines[start...])
        guard session.count > maxLines else { return session }
        let tail: [String] = Array(session.suffix(maxLines - 1))
        return [session[0]] + tail
    }

    static func json(_ lines: [String]) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let data: Data = (try? encoder.encode(Report(events: lines))) ?? Data("{}".utf8)
        return data + Data("\n".utf8)
    }
}

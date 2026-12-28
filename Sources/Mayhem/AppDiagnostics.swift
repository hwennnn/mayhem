import Foundation
import MayhemCore

enum AppDiagnostics {
    /// ~/Library/Logs/Mayhem/mayhem.log. The log holds states, sizes and timings only:
    /// nothing read from the screen, no names, no paths.
    static func fileLog() -> DiagnosticsLog {
        let folder = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Logs/Mayhem", isDirectory: true)
        if let folder {
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        return DiagnosticsLog(file: folder?.appendingPathComponent("mayhem.log"))
    }

    static func recordVersions(in log: DiagnosticsLog, contentPatch: String?) {
        let app = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String).flatMap { DiagnosticVersion($0) }
        log.record(.versions(
            app: app, contentPatch: contentPatch.flatMap { DiagnosticVersion($0) },
            os: DiagnosticVersion(ProcessInfo.processInfo.operatingSystemVersion)
        ))
    }
}

import Foundation

/// Riot names patches by year for players ("26.24") while its data files keep the older
/// numbering ("16.24"). Notes and tier data are matched on the data number and shown with the player's.
public enum PatchName {
    public static func display(_ dataPatch: String) -> String {
        let parts = dataPatch.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2, let major = Int(parts[0]), major >= 15, major < 20 else { return dataPatch }
        return (["\(major + 10)"] + parts.dropFirst().map(String.init)).joined(separator: ".")
    }
}

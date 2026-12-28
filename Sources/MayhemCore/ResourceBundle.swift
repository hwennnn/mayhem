import Foundation

extension Bundle {
    /// The bundle holding MayhemCore's resources. Use this instead of `Bundle.module`.
    ///
    /// SwiftPM's generated `Bundle.module` only looks beside the executable and at the
    /// build folder, and stops the process when neither exists. Inside an app bundle the
    /// resources live in Contents/Resources, so look there first.
    static let mayhemCore: Bundle = {
        let packaged = Bundle.main.resourceURL?.appendingPathComponent("Mayhem_MayhemCore.bundle")
        return packaged.flatMap(Bundle.init(url:)) ?? .module
    }()
}

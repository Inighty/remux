import Foundation

/// How this build reaches users.
///
/// Sideloaded builds can check GitHub Releases and hand updates to TrollStore or
/// the system share sheet. TestFlight and App Store builds suppress self-update.
enum RemuxDistributionChannel: String, Sendable, Equatable {
    case sideload
    case testFlight = "testflight"
    case appStore = "appstore"

    /// Read from `RemuxDistribution` in Info.plist; defaults to `.sideload`.
    static let current = RemuxDistributionChannel(
        infoValue: Bundle.main.object(forInfoDictionaryKey: "RemuxDistribution") as? String
    )

    init(infoValue: String?) {
        let normalized = infoValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self = normalized.flatMap(Self.init(rawValue:)) ?? .sideload
    }

    var allowsSelfUpdate: Bool {
        self == .sideload
    }
}

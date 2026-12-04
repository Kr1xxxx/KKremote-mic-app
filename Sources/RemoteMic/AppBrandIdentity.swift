import CoreGraphics
import Foundation

/// Single source of truth for runtime brand and storage isolation.
///
/// When packaged as `MIsay.app` (`CFBundleIdentifier == "com.misay.app"`), all
/// user-visible names, preference domains, Application Support / Logs / Diagnostics
/// directories, single-instance locks, default AppIcon selection, and virtual
/// microphone preferences are isolated from any side-by-side `SayAll.app` installation.
struct AppBrandIdentity: Equatable, Sendable {
    static let misayBundleIdentifier = "com.misay.app"
    static let misayVirtualMicUID = "MIsayV2ch_UID"
    static let misayVirtualMicName = "MIsay"
    static let misayDriverBundleIdentifier = "com.misay.MIsayV2ch"

    static let sayAllBundleIdentifier = "com.hd838a.RemoteMic"
    static let sayAllVirtualMicUID = "MiRemoteV2ch_UID"
    static let sayAllVirtualMicName = "SayAll"

    let isMIsay: Bool
    let displayName: String
    let bundleIdentifier: String
    let appSupportFolderName: String
    let logsFolderName: String
    let diagnosticsFolderName: String
    let logFilePrefix: String
    let preferredVirtualMicUID: String
    let preferredVirtualMicName: String
    let defaultAppIconIdentifier: AppIconIdentifier
    let defaultShowDockIcon: Bool
    let settingsWindowDefaultSize: CGSize
    let settingsWindowMinSize: CGSize
    let settingsMinimumContentSize: CGSize
    let settingsWindowAutosaveName: String

    static let misay = AppBrandIdentity(
        isMIsay: true,
        displayName: "MIsay",
        bundleIdentifier: misayBundleIdentifier,
        appSupportFolderName: "MIsay",
        logsFolderName: "MIsay",
        diagnosticsFolderName: "MIsay",
        logFilePrefix: "misay.app",
        preferredVirtualMicUID: misayVirtualMicUID,
        preferredVirtualMicName: misayVirtualMicName,
        defaultAppIconIdentifier: .standard,
        defaultShowDockIcon: false,
        settingsWindowDefaultSize: CGSize(width: 880, height: 620),
        settingsWindowMinSize: CGSize(width: 780, height: 540),
        settingsMinimumContentSize: CGSize(width: 780, height: 512),
        settingsWindowAutosaveName: "MIsaySettingsWindow"
    )

    static let sayAll = AppBrandIdentity(
        isMIsay: false,
        displayName: "SayAll",
        bundleIdentifier: sayAllBundleIdentifier,
        appSupportFolderName: "RemoteMic",
        logsFolderName: "RemoteMic",
        diagnosticsFolderName: "SayAll",
        logFilePrefix: "sayall.app",
        preferredVirtualMicUID: sayAllVirtualMicUID,
        preferredVirtualMicName: sayAllVirtualMicName,
        defaultAppIconIdentifier: .facetedDuck,
        defaultShowDockIcon: true,
        settingsWindowDefaultSize: CGSize(width: 1067, height: 760),
        settingsWindowMinSize: CGSize(width: 1067, height: 760),
        settingsMinimumContentSize: CGSize(width: 980, height: 732),
        settingsWindowAutosaveName: "RemoteMicSettings"
    )

    static func resolve(
        bundleIdentifier: String? = Bundle.main.bundleIdentifier,
        infoDictionary: [String: Any]? = Bundle.main.infoDictionary
    ) -> AppBrandIdentity {
        if let bundleIdentifier,
           bundleIdentifier.caseInsensitiveCompare(misayBundleIdentifier) == .orderedSame {
            return .misay
        }
        if let brandMode = (infoDictionary?["MIsayBrandMode"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased(),
           brandMode == "misay" {
            return .misay
        }
        return .sayAll
    }

    static var current: AppBrandIdentity {
        resolve()
    }
}

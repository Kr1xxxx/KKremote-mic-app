import Foundation

enum DoubaoAudioDevicePolicy {
    static let deviceUID = "MiRemoteV2ch_UID"
    static let deviceName = "SayAll"
    static let legacyDeviceName = "MiRemoteV 2ch"

    static let misayDeviceUID = AppBrandIdentity.misayVirtualMicUID
    static let misayDeviceName = AppBrandIdentity.misayVirtualMicName

    static var preferredDeviceUID: String {
        AppBrandIdentity.current.preferredVirtualMicUID
    }

    static var preferredDeviceName: String {
        AppBrandIdentity.current.preferredVirtualMicName
    }

    static func isSupportedDoubaoDriver(uid: String, name: String) -> Bool {
        uid == misayDeviceUID ||
            uid == deviceUID ||
            name == misayDeviceName ||
            name == legacyDeviceName
    }

    static func isBuiltInDriverUID(_ uid: String) -> Bool {
        uid == misayDeviceUID || uid == deviceUID
    }

    static func equivalentAvailableDevice(
        for uid: String,
        in devices: [AudioDeviceInfo],
        brand: AppBrandIdentity = .current
    ) -> AudioDeviceInfo? {
        guard isBuiltInDriverUID(uid) else { return nil }
        if let exact = devices.first(where: { $0.uid == uid }) {
            return exact
        }
        return device(in: devices, brand: brand)
    }

    static func device(
        in devices: [AudioDeviceInfo],
        brand: AppBrandIdentity = .current
    ) -> AudioDeviceInfo? {
        if brand.isMIsay {
            return devices.first { $0.uid == misayDeviceUID }
                ?? devices.first { $0.name == misayDeviceName }
                ?? devices.first { $0.uid == deviceUID }
                ?? devices.first { $0.name == legacyDeviceName }
        }
        // Prefer the stable UID, even if a physical device has the same name.
        return devices.first { $0.uid == deviceUID }
            ?? devices.first { $0.name == legacyDeviceName }
            ?? devices.first { $0.uid == misayDeviceUID }
    }
}

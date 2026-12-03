import Darwin
import Foundation

/// A complete Mac backup is deliberately not a marketplace sharing package.
/// Older readers reject its format before interpreting any configuration.
struct MacConfigurationBackup {
    static let format = "sayall-macos-configuration"
    static let maximumBytes = 32 * 1024 * 1024
    let host: Data
    let components: Data?

    func encoded(version: String, build: String) throws -> Data {
        var object: [String: Any] = [
            "format": Self.format, "schemaVersion": 2, "type": "personalBackup",
            "product": "SayAll", "platform": "macOS",
            "source": ["version": version, "build": build],
            "requirements": ["reader": "sayall-macos-configuration/2", "platform": "macOS",
                "minimumAppVersion": "2.0.0"],
            "configuration": try JSONSerialization.jsonObject(with: host)
        ]
        if let components { object["components"] = try JSONSerialization.jsonObject(with: components) }
        let data = try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
        guard data.count <= Self.maximumBytes else { throw AppConfigurationError.invalidValues }
        return data
    }

    static func decode(_ data: Data, platform: String = "macOS", version: String = "2.0.0") throws -> Self {
        guard data.count <= maximumBytes,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["format"] as? String == format,
              let schema = object["schemaVersion"] as? Int, [1, 2].contains(schema),
              object["type"] as? String == "personalBackup",
              object["product"] as? String == "SayAll",
              object["platform"] as? String == platform, platform == "macOS",
              let source = object["source"] as? [String: String],
              source["version"]?.isEmpty == false, source["build"]?.isEmpty == false,
              let requirements = object["requirements"] as? [String: String],
              requirements["reader"] == "sayall-macos-configuration/\(schema)",
              requirements["platform"] == platform,
              requirements["minimumAppVersion"] == "2.0.0",
              version.compare("2.0.0", options: .numeric) != .orderedAscending,
              let host = object["configuration"] as? [String: Any]
        else { throw AppConfigurationError.unsupportedVersion }
        let componentsData: Data?
        if let rawComponents = object["components"] {
            guard JSONSerialization.isValidJSONObject(rawComponents) else {
                throw AppConfigurationError.invalidValues
            }
            componentsData = try JSONSerialization.data(withJSONObject: rawComponents, options: [.sortedKeys])
        } else {
            componentsData = nil
        }
        return try .init(
            host: JSONSerialization.data(withJSONObject: host, options: [.sortedKeys]),
            components: componentsData
        )
    }

    static func read(_ url: URL) throws -> Data {
        guard url.isFileURL else { throw AppConfigurationError.invalidValues }
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw AppConfigurationError.invalidValues }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size >= 0,
              st.st_size <= off_t(maximumBytes) else {
            throw AppConfigurationError.invalidValues
        }
        var data = Data(capacity: Int(st.st_size))
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let count = Darwin.read(fd, &buffer, buffer.count)
            if count > 0 {
                if data.count + count > maximumBytes {
                    throw AppConfigurationError.invalidValues
                }
                data.append(contentsOf: buffer[0..<count])
            } else if count == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                throw AppConfigurationError.invalidValues
            }
        }
        return data
    }
}

enum ConfigurationImportDestination: Equatable {
    case settings
    case buttonProfiles

    static func detect(_ data: Data) throws -> Self {
        guard data.count <= MacConfigurationBackup.maximumBytes,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { throw AppConfigurationError.invalidValues }
        if object["format"] as? String == MacConfigurationBackup.format { return .settings }
        if object["format"] as? String == "sayall-transfer" {
            switch object["type"] as? String {
            case "personalBackup", "macro", "application": return .settings
            case "buttonProfile": return .buttonProfiles
            default: throw AppConfigurationError.invalidValues
            }
        }
        // 旧版个人配置没有 `format` 信封。这里只负责分流，字段校验仍由导入器完成。
        guard isLegacyPersonalConfiguration(object) else { throw AppConfigurationError.invalidValues }
        return .settings
    }

    private static func isLegacyPersonalConfiguration(_ object: [String: Any]) -> Bool {
        guard let version = object["formatVersion"] as? Int, [1, 2].contains(version),
              object["gainDB"] is NSNumber,
              object["selectedAudioDeviceUID"] is String,
              object["customMappingEnabled"] is Bool,
              object["buttonBindings"] is [String: Any],
              object["buttonShortcuts"] is [String: Any],
              object["secondaryButtonBindings"] is [String: Any],
              object["applicationLanguage"] is String,
              object["showDockIcon"] is Bool
        else { return false }
        return true
    }
}

/// Explicit preference list. Account, pairing, history, permissions and diagnostic state are not settings.
struct CompleteConfigurationPreferences: Codable {
    var remoteDeviceProfiles: [RemoteDeviceProfile]
    var selectedRemoteProfileID: UUID?
    var chromecastAllowSystemReservedKeys: Bool
    var chromecastSystemReservedExceptions: [String]
    var chromecastEnabled: Bool
    var chromecastVoiceMode: ChromecastVoiceMode
    var siriRemoteScrollArrowReversed: Bool
    /// 旧备份没有该字段；缺失时保持当前值，避免恢复旧配置把反馈重新打开。
    var siriRemoteCursorFeedbackVisible: Bool?
    /// 旧备份没有该字段；缺失时保持当前值。
    var mouseCursorIndicatorEnabled: Bool?
    var siriRemoteEnabled: Bool
    var siriRemoteNeedsUserAction: Bool
    var localTranscriptHistoryEnabled: Bool
    var localOriginalAudioRecordingEnabled: Bool
    var voiceTool: OnboardingVoiceTool?
}

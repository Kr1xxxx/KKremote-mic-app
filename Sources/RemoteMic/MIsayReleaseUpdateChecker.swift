import AppKit
import Foundation

struct MIsaySemanticVersion: Equatable, Comparable, Sendable {
    let major: Int
    let minor: Int
    let patch: Int
    let build: Int

    init(major: Int, minor: Int, patch: Int, build: Int = 0) {
        self.major = major
        self.minor = minor
        self.patch = patch
        self.build = build
    }

    static func parse(_ raw: String, fallbackBuild: Int = 0) -> MIsaySemanticVersion? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let pattern = #"(\d+)\.(\d+)(?:\.(\d+))?(?:[-+.( ]+(?:build[._-]?)?(\d+)\)?)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                  in: trimmed,
                  range: NSRange(trimmed.startIndex..., in: trimmed)
              ) else {
            return nil
        }

        func intGroup(_ index: Int) -> Int? {
            let range = match.range(at: index)
            guard range.location != NSNotFound,
                  let swiftRange = Range(range, in: trimmed) else {
                return nil
            }
            return Int(trimmed[swiftRange])
        }

        guard let major = intGroup(1), let minor = intGroup(2) else { return nil }
        let patch = intGroup(3) ?? 0
        let build = intGroup(4) ?? fallbackBuild
        return MIsaySemanticVersion(major: major, minor: minor, patch: patch, build: build)
    }

    static func < (lhs: MIsaySemanticVersion, rhs: MIsaySemanticVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        return lhs.build < rhs.build
    }

    var shortString: String {
        "\(major).\(minor).\(patch)"
    }
}

struct MIsayReleaseAsset: Equatable, Codable, Sendable {
    let name: String
    let browserDownloadURL: URL
    let size: Int

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
        case size
    }
}

struct MIsayGitHubRelease: Equatable, Codable, Sendable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL
    let draft: Bool
    let prerelease: Bool
    let assets: [MIsayReleaseAsset]

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case draft
        case prerelease
        case assets
    }
}

struct MIsayAvailableUpdate: Equatable, Sendable {
    let tagName: String
    let displayVersion: String
    let buildNumber: Int
    let title: String
    let releaseNotes: String
    let releasePageURL: URL
    let downloadURL: URL
}

enum MIsayUpdateCheckOutcome: Equatable, Sendable {
    case updateAvailable(MIsayAvailableUpdate)
    case upToDate(currentVersion: String)
    case noPublishedRelease(releasesPageURL: URL)
    case failed(message: String, releasesPageURL: URL)
}

enum MIsayReleaseUpdatePolicy {
    static let defaultRepository = "Kr1xxxx/KKremote-mic-app"
    static let skippedTagDefaultsKey = "misay.updates.skippedTag"

    private static let allowedDownloadHosts: Set<String> = [
        "github.com",
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
    ]

    static func repositorySlug(infoDictionary: [String: Any]? = Bundle.main.infoDictionary) -> String {
        if let raw = (infoDictionary?["MIsayGitHubReleasesRepo"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           isValidRepositorySlug(raw) {
            return raw
        }
        return defaultRepository
    }

    static func isValidRepositorySlug(_ slug: String) -> Bool {
        let parts = slug.split(separator: "/")
        guard parts.count == 2 else { return false }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_."))
        return parts.allSatisfy { part in
            !part.isEmpty && part.unicodeScalars.allSatisfy { allowed.contains($0) }
        }
    }

    static func releasesAPIURL(repository: String) -> URL {
        URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=10")!
    }

    static func releasesPageURL(repository: String) -> URL {
        URL(string: "https://github.com/\(repository)/releases")!
    }

    static func isAllowedExternalURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else {
            return false
        }
        return allowedDownloadHosts.contains(host)
    }

    static var currentArchitecture: String {
        #if arch(x86_64)
        return "x86_64"
        #else
        return "arm64"
        #endif
    }

    static func isMIsayRelease(_ release: MIsayGitHubRelease) -> Bool {
        if release.tagName.lowercased().hasPrefix("misay-") {
            return true
        }
        return release.assets.contains { asset in
            let lower = asset.name.lowercased()
            return lower.contains("misay") && (lower.hasSuffix(".dmg") || lower.hasSuffix(".zip"))
        }
    }

    static func selectPreferredDownloadURL(
        from release: MIsayGitHubRelease,
        architecture: String = currentArchitecture
    ) -> URL {
        let wantsIntel = architecture == "x86_64"
        let eligibleAssets = release.assets.filter { asset in
            let lower = asset.name.lowercased()
            guard lower.contains("misay") else { return false }
            let isArchMatch: Bool
            if wantsIntel {
                isArchMatch = lower.contains("intel") || lower.contains("x86_64")
            } else {
                isArchMatch = !lower.contains("intel") && !lower.contains("x86_64")
            }
            return isArchMatch && isAllowedExternalURL(asset.browserDownloadURL)
        }

        if let dmg = eligibleAssets.first(where: { $0.name.lowercased().hasSuffix(".dmg") }) {
            return dmg.browserDownloadURL
        }
        if let zip = eligibleAssets.first(where: { $0.name.lowercased().hasSuffix(".zip") }) {
            return zip.browserDownloadURL
        }
        return isAllowedExternalURL(release.htmlURL)
            ? release.htmlURL
            : releasesPageURL(repository: defaultRepository)
    }

    static func evaluate(
        releases: [MIsayGitHubRelease],
        currentShortVersion: String,
        currentBuildVersion: String,
        repository: String = defaultRepository,
        architecture: String = currentArchitecture
    ) -> MIsayUpdateCheckOutcome {
        let published = releases.filter { !$0.draft && isMIsayRelease($0) }
        guard !published.isEmpty else {
            return .noPublishedRelease(releasesPageURL: releasesPageURL(repository: repository))
        }

        let currentBuild = Int(currentBuildVersion.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let currentVersion = MIsaySemanticVersion.parse(currentShortVersion, fallbackBuild: currentBuild)
            ?? MIsaySemanticVersion(major: 0, minor: 0, patch: 0, build: currentBuild)

        // Prefer latest non-prerelease; if none exist yet, fall back to latest prerelease.
        let candidates = published.filter { !$0.prerelease }
        let searchPool = candidates.isEmpty ? published : candidates

        var bestRelease: (release: MIsayGitHubRelease, version: MIsaySemanticVersion)?
        for release in searchPool {
            let parsed = MIsaySemanticVersion.parse(release.tagName)
                ?? release.name.flatMap { MIsaySemanticVersion.parse($0) }
            guard let version = parsed else { continue }
            if let existing = bestRelease {
                if version > existing.version {
                    bestRelease = (release, version)
                }
            } else {
                bestRelease = (release, version)
            }
        }

        guard let winner = bestRelease else {
            return .noPublishedRelease(releasesPageURL: releasesPageURL(repository: repository))
        }

        guard winner.version > currentVersion else {
            return .upToDate(currentVersion: "\(currentShortVersion) (\(currentBuildVersion))")
        }

        let downloadURL = selectPreferredDownloadURL(from: winner.release, architecture: architecture)
        let pageURL = isAllowedExternalURL(winner.release.htmlURL)
            ? winner.release.htmlURL
            : releasesPageURL(repository: repository)

        return .updateAvailable(
            MIsayAvailableUpdate(
                tagName: winner.release.tagName,
                displayVersion: winner.version.shortString,
                buildNumber: winner.version.build,
                title: winner.release.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? winner.release.name!.trimmingCharacters(in: .whitespacesAndNewlines)
                    : "MIsay \(winner.release.tagName)",
                releaseNotes: winner.release.body?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                releasePageURL: pageURL,
                downloadURL: downloadURL
            )
        )
    }
}

@MainActor
final class MIsayReleaseUpdateChecker {
    typealias DataFetcher = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)

    private let localization: LocalizationStore
    private let updateInformation: UpdateInformationStore
    private let userDefaults: UserDefaults
    private let repository: String
    private let currentShortVersion: String
    private let currentBuildVersion: String
    private let fetcher: DataFetcher
    private let openURL: (URL) -> Void

    private var activeTask: Task<Void, Never>?
    private var startupTask: Task<Void, Never>?

    init(
        localization: LocalizationStore,
        updateInformation: UpdateInformationStore,
        userDefaults: UserDefaults = .standard,
        repository: String = MIsayReleaseUpdatePolicy.repositorySlug(),
        currentShortVersion: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "2.0.15",
        currentBuildVersion: String = (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? "0",
        fetcher: @escaping DataFetcher = MIsayReleaseUpdateChecker.defaultFetch,
        openURL: @escaping (URL) -> Void = { url in
            guard MIsayReleaseUpdatePolicy.isAllowedExternalURL(url) else { return }
            NSWorkspace.shared.open(url)
        }
    ) {
        self.localization = localization
        self.updateInformation = updateInformation
        self.userDefaults = userDefaults
        self.repository = repository
        self.currentShortVersion = currentShortVersion
        self.currentBuildVersion = currentBuildVersion
        self.fetcher = fetcher
        self.openURL = openURL
    }

    func cancelAll() {
        startupTask?.cancel()
        startupTask = nil
        activeTask?.cancel()
        activeTask = nil
    }

    func scheduleStartupSilentCheck(delaySeconds: TimeInterval = 8.0) {
        startupTask?.cancel()
        let delayNanoseconds = UInt64(max(delaySeconds, 0) * 1_000_000_000)
        AppLogger.shared.write(
            "UPDATE CHECK source=misay_github_releases phase=scheduled mode=startup_silent"
        )
        startupTask = Task { [weak self] in
            if delayNanoseconds > 0 {
                try? await Task.sleep(nanoseconds: delayNanoseconds)
            }
            guard !Task.isCancelled, let self else { return }
            await self.performCheck(userInitiated: false)
        }
    }

    func checkNow(userInitiated: Bool) {
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            guard let self else { return }
            await self.performCheck(userInitiated: userInitiated)
        }
    }

    @discardableResult
    func performCheck(userInitiated: Bool) async -> MIsayUpdateCheckOutcome {
        updateInformation.beginChecking()
        AppLogger.shared.write(
            "UPDATE CHECK source=misay_github_releases phase=started " +
                "mode=\(userInitiated ? "manual" : "startup_silent")"
        )

        let outcome = await fetchAndEvaluate()
        guard !Task.isCancelled else { return outcome }

        switch outcome {
        case let .updateAvailable(update):
            updateInformation.setAvailable(
                displayVersion: update.displayVersion,
                buildVersion: update.buildNumber > 0 ? String(update.buildNumber) : update.tagName,
                archiveURL: nil,
                fallbackDescription: update.releaseNotes.isEmpty ? nil : update.releaseNotes,
                localeIdentifier: localization.locale.identifier
            )
            AppLogger.shared.write(
                "UPDATE CHECK source=misay_github_releases phase=completed result=update_available " +
                    "tag=\(AppLogger.stableToken(update.tagName))"
            )
            let skippedTag = userDefaults.string(forKey: MIsayReleaseUpdatePolicy.skippedTagDefaultsKey)
            if userInitiated || skippedTag != update.tagName {
                presentUpdateAvailableAlert(update, allowSkip: !userInitiated)
            }

        case let .upToDate(version):
            updateInformation.setUpToDate()
            AppLogger.shared.write(
                "UPDATE CHECK source=misay_github_releases phase=completed result=up_to_date"
            )
            if userInitiated {
                presentUpToDateAlert(currentVersion: version)
            }

        case let .noPublishedRelease(releasesPageURL):
            updateInformation.setUpToDate()
            AppLogger.shared.write(
                "UPDATE CHECK source=misay_github_releases phase=completed result=no_published_release"
            )
            if userInitiated {
                presentNoReleaseAlert(releasesPageURL: releasesPageURL)
            }

        case let .failed(message, releasesPageURL):
            updateInformation.setUnavailable()
            AppLogger.shared.write(
                "UPDATE CHECK source=misay_github_releases phase=failed result=error"
            )
            if userInitiated {
                presentFailedAlert(message: message, releasesPageURL: releasesPageURL)
            }
        }

        return outcome
    }

    func fetchAndEvaluate() async -> MIsayUpdateCheckOutcome {
        let apiURL = MIsayReleaseUpdatePolicy.releasesAPIURL(repository: repository)
        let pageURL = MIsayReleaseUpdatePolicy.releasesPageURL(repository: repository)
        var request = URLRequest(url: apiURL)
        request.timeoutInterval = 15
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MIsay/\(currentShortVersion)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await fetcher(request)
            guard (200...299).contains(response.statusCode) else {
                if response.statusCode == 404 {
                    return .noPublishedRelease(releasesPageURL: pageURL)
                }
                return .failed(
                    message: "HTTP \(response.statusCode)",
                    releasesPageURL: pageURL
                )
            }
            let releases = try JSONDecoder().decode([MIsayGitHubRelease].self, from: data)
            return MIsayReleaseUpdatePolicy.evaluate(
                releases: releases,
                currentShortVersion: currentShortVersion,
                currentBuildVersion: currentBuildVersion,
                repository: repository
            )
        } catch {
            return .failed(
                message: error.localizedDescription,
                releasesPageURL: pageURL
            )
        }
    }

    private static func defaultFetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }

    private var isChinese: Bool {
        localization.locale.identifier.lowercased().hasPrefix("zh")
    }

    private func presentUpdateAvailableAlert(_ update: MIsayAvailableUpdate, allowSkip: Bool) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        if isChinese {
            alert.messageText = "发现 MIsay 新版本 \(update.tagName)"
            let notesPreview = Self.condensedNotes(update.releaseNotes)
            let base = "当前版本：\(currentShortVersion) (\(currentBuildVersion))，最新可用版本：\(update.displayVersion)。"
            alert.informativeText = notesPreview.isEmpty
                ? base + "\n\n点击「下载安装包」将直接打开新版无签名安装包下载。"
                : base + "\n\n更新内容：\n\(notesPreview)"
            alert.addButton(withTitle: "下载安装包")
            alert.addButton(withTitle: "查看发布页面")
            alert.addButton(withTitle: allowSkip ? "跳过此版本" : "稍后")
        } else {
            alert.messageText = "MIsay \(update.tagName) Is Available"
            let notesPreview = Self.condensedNotes(update.releaseNotes)
            let base = "Current version: \(currentShortVersion) (\(currentBuildVersion)). Latest release: \(update.displayVersion)."
            alert.informativeText = notesPreview.isEmpty
                ? base + "\n\nClick Download Installer to open the unsigned macOS package download."
                : base + "\n\nRelease notes:\n\(notesPreview)"
            alert.addButton(withTitle: "Download Installer")
            alert.addButton(withTitle: "View Release Page")
            alert.addButton(withTitle: allowSkip ? "Skip This Version" : "Later")
        }

        let response = alert.runModal()
        switch response {
        case .alertFirstButtonReturn:
            openURL(update.downloadURL)
        case .alertSecondButtonReturn:
            openURL(update.releasePageURL)
        case .alertThirdButtonReturn where allowSkip:
            userDefaults.set(update.tagName, forKey: MIsayReleaseUpdatePolicy.skippedTagDefaultsKey)
        default:
            break
        }
    }

    private func presentUpToDateAlert(currentVersion: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        if isChinese {
            alert.messageText = "MIsay 已是最新版本"
            alert.informativeText = "当前版本 \(currentVersion) 已是 GitHub Releases 中的最新正式发布版本。"
            alert.addButton(withTitle: "好")
            alert.addButton(withTitle: "打开发布页面")
        } else {
            alert.messageText = "MIsay Is Up to Date"
            alert.informativeText = "Version \(currentVersion) is the latest published GitHub Release."
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Open Releases")
        }
        if alert.runModal() == .alertSecondButtonReturn {
            openURL(MIsayReleaseUpdatePolicy.releasesPageURL(repository: repository))
        }
    }

    private func presentNoReleaseAlert(releasesPageURL: URL) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .informational
        if isChinese {
            alert.messageText = "当前已是最新版本"
            alert.informativeText = "当前版本：\(currentShortVersion) (\(currentBuildVersion))。仓库 \(repository) 暂未发布更新的 GitHub Release。"
            alert.addButton(withTitle: "好")
            alert.addButton(withTitle: "打开发布页面")
        } else {
            alert.messageText = "No Newer Release Found"
            alert.informativeText = "Current version: \(currentShortVersion) (\(currentBuildVersion)). No newer GitHub Release is published in \(repository) yet."
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Open Releases")
        }
        if alert.runModal() == .alertSecondButtonReturn {
            openURL(releasesPageURL)
        }
    }

    private func presentFailedAlert(message: String, releasesPageURL: URL) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        if isChinese {
            alert.messageText = "检查 MIsay 更新失败"
            alert.informativeText = "无法连接 GitHub Releases 检查更新（\(message)）。你可以检查网络后重试，或直接打开发布页面查看。"
            alert.addButton(withTitle: "好")
            alert.addButton(withTitle: "打开发布页面")
        } else {
            alert.messageText = "Could Not Check for Updates"
            alert.informativeText = "Unable to reach GitHub Releases (\(message)). Check your network connection or open the Releases page directly."
            alert.addButton(withTitle: "OK")
            alert.addButton(withTitle: "Open Releases")
        }
        if alert.runModal() == .alertSecondButtonReturn {
            openURL(releasesPageURL)
        }
    }

    private static func condensedNotes(_ raw: String) -> String {
        let lines = raw
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return "" }
        let limited = lines.prefix(6).joined(separator: "\n")
        return limited.count > 360 ? String(limited.prefix(357)) + "…" : limited
    }
}

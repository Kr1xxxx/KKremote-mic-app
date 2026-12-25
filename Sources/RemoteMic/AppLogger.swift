import CryptoKit
import Darwin
import Foundation
import OSLog

final class AppLogger: PublicDiagnosticEventSink {
    struct Metadata: Equatable {
        let processID: Int32
        let version: String
        let build: String

        static func current(
            bundle: Bundle = .main,
            processInfo: ProcessInfo = .processInfo
        ) -> Metadata {
            Metadata(
                processID: processInfo.processIdentifier,
                version: bundle.object(
                    forInfoDictionaryKey: "CFBundleShortVersionString"
                ) as? String ?? "unknown",
                build: bundle.object(
                    forInfoDictionaryKey: "CFBundleVersion"
                ) as? String ?? "unknown"
            )
        }
    }

    typealias RetirementHandler = (URL) throws -> Void

    static let shared = AppLogger()

    let logURL: URL
    let isEnabled: Bool

    var logDirectoryURL: URL {
        logURL.deletingLastPathComponent()
    }

    private static let systemLogger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "SayAll",
        category: "AppLogger"
    )
    static let defaultMaximumFileSize: UInt64 = 10_000_000
    static let defaultPlaintextMaximumFileSize: UInt64 = 5 * 1_024 * 1_024
    private static let maximumPublicEvents = 256
    private static let controlOrNewlineScalars = CharacterSet.controlCharacters.union(.newlines)

    private let queue = DispatchQueue(label: "RemoteMic.logger")
    private let queueKey = DispatchSpecificKey<UInt8>()
    private let formatter: ISO8601DateFormatter
    private let metadata: Metadata
    private let maximumFileSize: UInt64
    private let fileManager: FileManager
    private let now: () -> Date
    private let reportFailure: (String) -> Void
    private var sessionID: Data
    private var activeLogURL: URL
    private var activeDescriptor: Int32 = -1
    private var segment = 0
    private var headerSize: UInt64 = 0
    private var needsFreshSegment = false
    private let publicKeyDataProvider: () -> Data?
    private let maximumFileCount: Int
    private let maximumDirectorySize: UInt64
    private let retentionInterval: TimeInterval
    private let retirementHandler: RetirementHandler
    private var lastMessage: String?
    private var repeatCount = 0
    private var firstRepeatDate: Date?
    private var lastRepeatDate: Date?
    private struct Observation {
        var message: String
        var repeatCount = 0
        var firstRepeatDate: Date?
        var lastRepeatDate: Date?
    }
    private var observations: [String: Observation] = [:]
    private static let observationWindow: TimeInterval = 60
    private static let maximumObservations = 32
    private var pendingWriteFailures = 0
    private var retentionSummary: String?
    private var fileKey: SymmetricKey?
    private var nextSequence: UInt64 = 0
    private var publicEvents: [PublicDiagnosticEvent] = []
    private let publicEventStore: PublicDiagnosticEventStore?
    private let plaintextLogURL: URL
    private let plaintextBackupLogURL: URL
    private let lockURL: URL
    private let plaintextMaximumFileSize: UInt64
    private var usesPlaintextFallback = false
    private var lockDescriptor: Int32 = -1
    private var lockInode: ino_t = 0
    private var lockDevice: dev_t = 0
    private var plaintextDescriptor: Int32 = -1
    private var plaintextInode: ino_t = 0
    private var plaintextDevice: dev_t = 0

    private convenience init() {
        let fileManager = FileManager.default
        let brand = AppBrandIdentity.current
        let base = fileManager.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent(brand.logsFolderName, isDirectory: true)
        let sessionName = UUID().uuidString.replacingOccurrences(of: "-", with: "")
            .prefix(8)
        let day = Self.dayIdentifier(Date())
        let loggingEnabled = Self.shouldEnableSharedLogging()
        self.init(
            logURL: base.appendingPathComponent(
                "\(brand.logFilePrefix)-\(day)-session-\(sessionName).rmlog"
            ),
            metadata: .current(),
            fileManager: fileManager,
            publicKeyDataProvider: { DiagnosticLogPublicKeyConfiguration.current() },
            publicEventStore: loggingEnabled ? PublicDiagnosticEventStore(
                fileURL: fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("\(brand.diagnosticsFolderName)/Diagnostics/public-events.json"),
                persistenceDebounceInterval: 2.0,
                onPersistenceError: { error in
                    Self.systemLogger.error(
                        "public_event_store_write_failed \(Self.errorFields(error), privacy: .public)"
                    )
                }
            ) : nil,
            isEnabled: loggingEnabled
        )
    }

    init(
        logURL: URL,
        metadata: Metadata = .current(),
        maximumFileSize: UInt64 = AppLogger.defaultMaximumFileSize,
        plaintextMaximumFileSize: UInt64? = nil,
        archiveCount: Int = 15,
        fileManager: FileManager = .default,
        retirementHandler: RetirementHandler? = nil,
        maximumDirectorySize: UInt64 = 32 * 1_024 * 1_024,
        retentionInterval: TimeInterval = 7 * 24 * 60 * 60,
        now: @escaping () -> Date = Date.init,
        reportFailure: ((String) -> Void)? = nil,
        publicKeyDataProvider: @escaping () -> Data? = {
            DiagnosticLogPublicKeyConfiguration.current()
        },
        publicEventStore: PublicDiagnosticEventStore? = nil,
        isEnabled: Bool = true
    ) {
        queue.setSpecific(key: queueKey, value: 1)
        self.logURL = logURL
        self.activeLogURL = logURL
        self.lockURL = logURL.deletingLastPathComponent()
            .appendingPathComponent(".sayall-diagnostic-log.lock")
        let plaintextURL = Self.plaintextLogURL(for: logURL)
        self.plaintextLogURL = plaintextURL
        self.plaintextBackupLogURL = plaintextURL.appendingPathExtension("1")
        self.publicKeyDataProvider = publicKeyDataProvider
        self.maximumFileCount = max(1, archiveCount + 1)
        self.maximumDirectorySize = max(maximumFileSize, maximumDirectorySize)
        self.retentionInterval = max(1, retentionInterval)
        self.retirementHandler = retirementHandler ?? { url in
            _ = try fileManager.trashItem(at: url, resultingItemURL: nil)
        }
        self.isEnabled = isEnabled
        self.metadata = Metadata(
            processID: metadata.processID,
            version: Self.stableToken(metadata.version),
            build: Self.stableToken(metadata.build)
        )
        let resolvedMaximumFileSize = max(1, maximumFileSize)
        self.maximumFileSize = resolvedMaximumFileSize
        self.plaintextMaximumFileSize = max(
            1,
            plaintextMaximumFileSize ?? min(resolvedMaximumFileSize, Self.defaultPlaintextMaximumFileSize)
        )
        self.fileManager = fileManager
        self.now = now
        self.reportFailure = reportFailure ?? { message in
            Self.systemLogger.error("\(message, privacy: .public)")
        }
        self.sessionID = DiagnosticLogEnvelope.sessionID()
        self.publicEventStore = publicEventStore

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        self.formatter = formatter

        guard isEnabled else { return }
        do {
            try ensureLogDirectoryExists()

            guard publicKeyDataProvider() != nil else {
                usesPlaintextFallback = true
                try withExclusiveLogLock {
                    try preparePlaintextLog()
                }
                diagnose("encryption_public_key_missing")
                appendPlaintextRecord(
                    message: "LOGGING mode=plaintext reason=encryption_public_key_missing",
                    date: now(),
                    alreadyNormalized: true
                )
                return
            }
            try withExclusiveLogLock {
                try createSegment()
                applyRetention()
            }
        } catch {
            diagnose("session_file_create_failed", error: error)
        }
    }

    func write(_ message: String) {
        guard isEnabled else { return }
        queue.async { [weak self] in
            guard let self else { return }
            let date = self.now()
            let normalized = Self.singleLine(message)
            if let key = Self.observationKey(normalized) {
                self.flushRepeats()
                self.lastMessage = nil
                self.appendObservation(normalized, key: key, date: date)
                return
            }
            self.flushObservationRepeats(at: date)
            if self.lastMessage == normalized && Self.isCoalescibleState(normalized) {
                self.repeatCount += 1
                self.firstRepeatDate = self.firstRepeatDate ?? date
                self.lastRepeatDate = date
                // Emit a bounded heartbeat even if this state never changes.
                if self.repeatCount >= 100 || date.timeIntervalSince(self.firstRepeatDate ?? date) >= 30 {
                    self.flushRepeats()
                }
                return
            }
            self.flushRepeats()
            self.lastMessage = normalized
            self.appendRecord(message: normalized, date: date, alreadyNormalized: true)
        }
    }

    /// Writes a redacted diagnostic snapshot as ordered encrypted records.
    func writeDiagnosticSummary(_ summary: String, event: String) {
        guard isEnabled else { return }
        let normalizedEvent = Self.singleLine(event)
        let lines = summary
            .split(omittingEmptySubsequences: false) { character in
                character == "\n" || character == "\r"
            }
            .map { Self.singleLine(String($0)) }
        queue.async { [weak self] in
            guard let self else { return }
            self.flushRepeats()
            self.lastMessage = nil
            let eventDate = self.now()
            self.flushObservationRepeats(at: eventDate)
            self.appendRecord(message: "\(normalizedEvent) BEGIN", date: eventDate, alreadyNormalized: true)
            for line in lines {
                self.appendRecord(
                    message: "\(normalizedEvent) FIELD \(line)",
                    date: eventDate,
                    alreadyNormalized: true
                )
            }
            self.appendRecord(message: "\(normalizedEvent) END", date: eventDate, alreadyNormalized: true)
        }
    }

    /// Retains upload-approved events across launches and writes the encrypted
    /// local file. The private transport never reads the local file.
    func record(_ event: PublicDiagnosticEvent) {
        guard isEnabled else { return }
        queue.async { [weak self] in
            guard let self else { return }
            self.flushObservationRepeats(at: self.now())
            self.flushRepeats()
            self.lastMessage = nil
            if let publicEventStore = self.publicEventStore, event.isApprovedForUpload {
                do { try publicEventStore.append(event) }
                catch {
                    self.publicEvents.append(event)
                    self.diagnose("public_event_store_write_failed", error: error)
                }
            } else {
                self.publicEvents.append(event)
            }
            if self.publicEvents.count > Self.maximumPublicEvents {
                self.publicEvents.removeFirst(self.publicEvents.count - Self.maximumPublicEvents)
            }
            self.appendRecord(message: event.canonicalLine, date: self.now())
        }
    }

    func write(publicEvent: PublicDiagnosticEvent) {
        record(publicEvent)
    }

    func publicDiagnosticEvents() -> [PublicDiagnosticEvent] {
        guard isEnabled else { return [] }
        return queue.sync {
            guard let publicEventStore else { return publicEvents }
            let stored = publicEventStore.pending()
            let pending = stored + publicEvents.filter { $0.isApprovedForUpload && !stored.contains($0) }
            return Array(pending.suffix(Self.maximumPublicEvents))
        }
    }

    func markPublicDiagnosticEventsUploaded(_ uploadedEvents: [PublicDiagnosticEvent]) {
        guard isEnabled, !uploadedEvents.isEmpty else { return }
        queue.sync {
            do { try publicEventStore?.acknowledge(uploadedEvents) }
            catch { diagnose("public_event_store_acknowledge_failed", error: error) }
            for uploadedEvent in uploadedEvents {
                guard let index = publicEvents.firstIndex(of: uploadedEvent) else { continue }
                publicEvents.remove(at: index)
            }
        }
    }

    func flush() {
        guard isEnabled else { return }
        queue.sync {
            flushObservationRepeats(at: now())
            flushRepeats()
            if let publicEventStore {
                do { try publicEventStore.flush() }
                catch { diagnose("public_event_store_write_failed", error: error) }
            }
        }
    }

    deinit {
        if isEnabled {
            if DispatchQueue.getSpecific(key: queueKey) != nil {
                flushObservationRepeats(at: now())
                flushRepeats()
                try? publicEventStore?.flush()
            } else {
                queue.sync {
                    flushObservationRepeats(at: now())
                    flushRepeats()
                    try? publicEventStore?.flush()
                }
            }
        }
        if activeDescriptor >= 0 { _ = Darwin.close(activeDescriptor) }
        closePlaintextDescriptor()
        closeLockDescriptor()
    }

    private static func isCoalescibleState(_ message: String) -> Bool {
        // Only stable observations, never requests, errors, or terminal results.
        ["HID PERMISSIONS ", "HID FILTER ", "AUDIO HEALTH ready "].contains { message.hasPrefix($0) }
    }

    /// Only repeated discovery observations are aggregated. Connections, errors,
    /// voice events and typed diagnostic results keep their individual records.
    private static func observationKey(_ message: String) -> String? {
        if message.hasPrefix("BLE CENTRAL state=4 ") ||
            message.hasPrefix("BLE CENTRAL state=5 ") ||
            message == "BLE SCANNING" ||
            message.hasPrefix("BLE SYSTEM CONNECTED CANDIDATES ") ||
            // 每发现一台不相关设备就写一条，条数随环境里 BLE 设备数量线性增长；
            // 按 60 秒窗口聚合成一条，仍保留重复次数与首末时间。
            message.hasPrefix("BLE ADOPT IGNORED ") ||
            message.hasPrefix("BLE REJECTED ") ||
            message == "CHROMECAST LINK state=searching" ||
            message.hasPrefix("CHROMECAST LINK state=unsupported(") {
            return message
        }
        if message.hasPrefix("CHROMECAST CONNECTION state=discovering ") ||
            message.hasPrefix("CHROMECAST CONNECTION state=unavailable ") {
            return message.replacingOccurrences(
                of: #" sequence=\d+"#, with: "", options: .regularExpression
            )
        }
        return nil
    }

    private func appendObservation(_ message: String, key: String, date: Date) {
        let expired = observations.keys.filter {
            guard let first = observations[$0]?.firstRepeatDate else { return false }
            return date.timeIntervalSince(first) >= Self.observationWindow
        }
        for key in expired.sorted() { flushObservation(key: key, at: date) }
        guard var observation = observations[key] else {
            if observations.count >= Self.maximumObservations,
               let evictedKey = observations.keys.sorted().first {
                flushObservation(key: evictedKey, at: date)
                observations.removeValue(forKey: evictedKey)
            }
            observations[key] = Observation(message: message)
            appendRecord(message: message, date: date, alreadyNormalized: true)
            return
        }
        observation.message = message
        observation.repeatCount += 1
        observation.firstRepeatDate = observation.firstRepeatDate ?? date
        observation.lastRepeatDate = date
        observations[key] = observation
    }

    private func flushObservationRepeats(at date: Date) {
        for key in observations.keys.sorted() { flushObservation(key: key, at: date) }
        observations.removeAll(keepingCapacity: true)
    }

    private func flushObservation(key: String, at date: Date) {
        guard var observation = observations[key], observation.repeatCount > 0,
              let first = observation.firstRepeatDate, let last = observation.lastRepeatDate
        else { return }
        appendRecord(
            message: "LOG REPEAT aggregation=discovery_observation repeat_count=\(observation.repeatCount) " +
                "first_at_ms=\(Int64(first.timeIntervalSince1970 * 1_000)) " +
                "last_at_ms=\(Int64(last.timeIntervalSince1970 * 1_000)) " +
                "last_observation=\(observation.message)",
            date: date,
            alreadyNormalized: true
        )
        observation.repeatCount = 0
        observation.firstRepeatDate = nil
        observation.lastRepeatDate = nil
        observations[key] = observation
    }

    private func flushRepeats() {
        guard repeatCount > 0, let message = lastMessage,
              let first = firstRepeatDate, let last = lastRepeatDate else { return }
        appendRecord(
            message: "LOG REPEAT repeat_count=\(repeatCount) " +
                "first_at_ms=\(Int64(first.timeIntervalSince1970 * 1000)) " +
                "last_at_ms=\(Int64(last.timeIntervalSince1970 * 1000)) state=\(message)",
            date: last,
            alreadyNormalized: true
        )
        repeatCount = 0
        firstRepeatDate = nil
        lastRepeatDate = nil
    }

    /// Test-only style entry point that still writes encrypted data.
    func writeSynchronously(_ message: String, at date: Date) {
        guard isEnabled else { return }
        queue.sync {
            flushObservationRepeats(at: date)
            flushRepeats()
            lastMessage = nil
            appendRecord(message: message, date: date)
        }
    }

    static func shouldEnableSharedLogging(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> Bool {
        let isXCTestProcess = arguments.contains { argument in
            argument.contains(".xctest")
        }
        let hasTestEnvironment = environment["XCTestConfigurationFilePath"] != nil ||
            environment["XCTestBundlePath"] != nil ||
            environment["XCTestSessionIdentifier"] != nil
        return !isXCTestProcess && !hasTestEnvironment
    }

    static func errorFields(_ error: Error) -> String {
        let cocoaError = error as NSError
        return errorFields(domain: cocoaError.domain, code: cocoaError.code)
    }

    static func errorFields(
        domain: String,
        code: Int,
        fieldPrefix: String = "error"
    ) -> String {
        let prefix = stableToken(fieldPrefix)
        return "\(prefix)_domain=\(stableToken(domain)) \(prefix)_code=\(code)"
    }

    static func optionalErrorFields(_ error: Error?) -> String {
        guard let error else { return "error_domain=none error_code=0" }
        return errorFields(error)
    }

    static func stableToken(_ value: String) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(value.utf8.count)
        for scalar in value.unicodeScalars {
            let code = scalar.value
            switch code {
            case 48 ... 57, 65 ... 90, 97 ... 122, 45, 46, 95:
                bytes.append(UInt8(code))
            default:
                bytes.append(0x5F)
            }
        }
        return bytes.isEmpty ? "unknown" : String(decoding: bytes, as: UTF8.self)
    }

    private func appendRecord(message: String, date: Date, alreadyNormalized: Bool = false) {
        if usesPlaintextFallback {
            appendPlaintextRecord(message: message, date: date, alreadyNormalized: alreadyNormalized)
            return
        }
        let normalizedMessage = alreadyNormalized ? message : Self.singleLine(message)
        do {
            // Size includes framing and AES-GCM overhead. Reject one oversized event,
            // rather than creating empty segments or silently breaking the size budget.
            func encryptedRecord() throws -> Data {
                guard let fileKey else { throw DiagnosticLogEnvelope.Error.invalidRecord }
                let line = "\(formatter.string(from: date)) pid=\(metadata.processID) " +
                    "ver=\(metadata.version) build=\(metadata.build) seq=\(nextSequence) " +
                    "\(normalizedMessage)\n"
                let sealed = try AES.GCM.seal(Data(line.utf8), using: fileKey,
                    authenticating: DiagnosticLogEnvelope.associatedData(sessionID: sessionID, sequence: nextSequence))
                guard let combined = sealed.combined, combined.count <= Int(UInt32.max)
                else { throw DiagnosticLogEnvelope.Error.invalidRecord }
                var length = UInt32(combined.count).bigEndian
                var record = withUnsafeBytes(of: &length) { Data($0) }
                record.append(combined)
                return record
            }
            var appended = false
            try withExclusiveLogLock {
                if needsFreshSegment { try rotateSegment() }
                var record = try encryptedRecord()
                guard UInt64(record.count) + headerSize <= maximumFileSize else {
                    pendingWriteFailures += 1
                    reportFailure("encrypted_log_record_too_large")
                    return
                }
                if fileSize(at: activeLogURL) + UInt64(record.count) > maximumFileSize {
                    try rotateSegment()
                    record = try encryptedRecord()
                }
                try appendAtomically(record)
                nextSequence += 1
                appended = true
            }
            guard appended else { return }
            if let summary = retentionSummary {
                retentionSummary = nil
                appendRecord(message: summary, date: date)
            }
            if pendingWriteFailures > 0 {
                let count = pendingWriteFailures
                pendingWriteFailures = 0
                appendRecord(message: "LOG GAP phase=recovered lost_record_count=\(count)", date: date)
            }
        } catch {
            pendingWriteFailures += 1
            needsFreshSegment = fileKey != nil
            diagnose("encrypted_log_write_failed", error: error)
        }
    }

    private func createSegment() throws {
        guard let publicKeyData = publicKeyDataProvider() else {
            throw DiagnosticLogEnvelope.Error.invalidPublicKey
        }
        let session = try DiagnosticLogEnvelope.makeSession(publicKeyData: publicKeyData)
        try session.header.write(to: activeLogURL, options: .withoutOverwriting)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: activeLogURL.path)
        let descriptor = Darwin.open(activeLogURL.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard descriptor >= 0 else { throw POSIXError(.EIO) }
        guard flock(descriptor, LOCK_SH | LOCK_NB) == 0 else {
            _ = Darwin.close(descriptor)
            throw POSIXError(.EIO)
        }
        if activeDescriptor >= 0 { _ = Darwin.close(activeDescriptor) }
        activeDescriptor = descriptor
        headerSize = UInt64(session.header.count)
        sessionID = session.sessionID
        fileKey = session.fileKey
        nextSequence = 0
    }

    private func rotateSegment() throws {
        let previousURL = activeLogURL
        segment += 1
        activeLogURL = logURL.deletingPathExtension().appendingPathExtension("part-\(segment).rmlog")
        do { try createSegment() }
        catch { activeLogURL = previousURL; throw error }
        needsFreshSegment = false
        applyRetention()
    }

    private func applyRetention() {
        do { try retireOldSegments() }
        catch {
            diagnose("encrypted_log_retirement_failed", error: error)
            retentionSummary = "LOG RETENTION phase=failed \(Self.errorFields(error))"
        }
    }

    private func retireOldSegments() throws {
        let urls = try fileManager.contentsOfDirectory(at: logDirectoryURL,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .fileSizeKey])
        var files: [(url: URL, date: Date, size: UInt64)] = []
        for url in urls {
            guard url.lastPathComponent.range(of:
                #"^sayall\.app-\d{4}-\d{2}-\d{2}-session-[A-Fa-f0-9]{8}(\.part-\d+)?\.rmlog$"#,
                options: .regularExpression) != nil else { continue }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey,
                .contentModificationDateKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            files.append((url, values.contentModificationDate ?? now(), UInt64(max(0, values.fileSize ?? 0))))
        }
        files.sort { $0.date < $1.date }
        var total = files.reduce(UInt64(0)) { $0 + $1.size }
        let target = maximumDirectorySize > maximumFileSize ? maximumDirectorySize - maximumFileSize : maximumDirectorySize
        let cutoff = now().addingTimeInterval(-retentionInterval)
        var count = 0
        var remainingFileCount = files.count
        var bytes: UInt64 = 0
        var blocked = 0
        for file in files where file.url != activeLogURL && (file.date < cutoff || total > target || remainingFileCount > maximumFileCount) {
            let descriptor = Darwin.open(file.url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
            guard descriptor >= 0 else { blocked += 1; continue }
            defer { _ = Darwin.close(descriptor) }
            // A live process keeps a shared lock. Never retire its active segment.
            guard flock(descriptor, LOCK_EX | LOCK_NB) == 0 else { blocked += 1; continue }
            do {
                try retirementHandler(file.url)
                count += 1
                remainingFileCount -= 1
                bytes += file.size
                total -= file.size
            } catch { blocked += 1; diagnose("encrypted_log_retirement_failed", error: error) }
        }
        if count > 0 || blocked > 0 {
            // Do not recurse through appendRecord while holding the directory lock.
            reportFailure("encrypted_log_retention retired_count=\(count) retired_bytes=\(bytes) blocked_count=\(blocked)")
            retentionSummary = "LOG RETENTION retired_count=\(count) retired_bytes=\(bytes) blocked_count=\(blocked)"
        }
    }

    private func appendAtomically(_ data: Data) throws {
        try appendAtomically(data, to: activeLogURL)
    }

    private func appendAtomically(_ data: Data, to url: URL) throws {
        let descriptor = Darwin.open(
            url.path,
            O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC | O_NOFOLLOW,
            mode_t(S_IRUSR | S_IWUSR)
        )
        guard descriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { _ = Darwin.close(descriptor) }
        try writeAll(data, toDescriptor: descriptor)
    }

    private func writeAll(_ data: Data, toDescriptor descriptor: Int32) throws {
        try data.withUnsafeBytes { buffer in
            guard let baseAddress = buffer.baseAddress else { return }
            var offset = 0
            while offset < buffer.count {
                let written = Darwin.write(
                    descriptor,
                    baseAddress.advanced(by: offset),
                    buffer.count - offset
                )
                if written > 0 {
                    offset += written
                    continue
                }
                let errorCode = written == 0 ? EIO : errno
                if errorCode == EINTR { continue }
                throw POSIXError(POSIXErrorCode(rawValue: errorCode) ?? .EIO)
            }
        }
    }

    private func closePlaintextDescriptor() {
        if plaintextDescriptor >= 0 {
            _ = Darwin.close(plaintextDescriptor)
            plaintextDescriptor = -1
        }
        plaintextInode = 0
        plaintextDevice = 0
    }

    private func closeLockDescriptor() {
        if lockDescriptor >= 0 {
            _ = Darwin.close(lockDescriptor)
            lockDescriptor = -1
        }
        lockInode = 0
        lockDevice = 0
    }

    private func ensureLogDirectoryExists() throws {
        try fileManager.createDirectory(
            at: logDirectoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: logDirectoryURL.path
        )
    }

    private func preparePlaintextLog() throws {
        var descriptor = Darwin.open(
            plaintextLogURL.path,
            O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC | O_NOFOLLOW,
            mode_t(S_IRUSR | S_IWUSR)
        )
        if descriptor < 0 && errno == ENOENT {
            try ensureLogDirectoryExists()
            descriptor = Darwin.open(
                plaintextLogURL.path,
                O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC | O_NOFOLLOW,
                mode_t(S_IRUSR | S_IWUSR)
            )
        }
        guard descriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard Darwin.fchmod(descriptor, mode_t(S_IRUSR | S_IWUSR)) == 0 else {
            let errorCode = errno
            _ = Darwin.close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: errorCode) ?? .EIO)
        }
        var fdStat = stat()
        guard Darwin.fstat(descriptor, &fdStat) == 0 else {
            let errorCode = errno
            _ = Darwin.close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: errorCode) ?? .EIO)
        }
        guard (fdStat.st_mode & S_IFMT) == S_IFREG else {
            _ = Darwin.close(descriptor)
            throw POSIXError(.EINVAL)
        }
        closePlaintextDescriptor()
        plaintextDescriptor = descriptor
        plaintextInode = fdStat.st_ino
        plaintextDevice = fdStat.st_dev
    }

    private func appendPlaintextRecord(message: String, date: Date, alreadyNormalized: Bool = false) {
        do {
            let normalizedMessage = alreadyNormalized ? message : Self.singleLine(message)
            let line = "\(formatter.string(from: date)) pid=\(metadata.processID) " +
                "ver=\(metadata.version) build=\(metadata.build) seq=\(nextSequence) " +
                "\(normalizedMessage)\n"
            let data = Data(line.utf8)
            try withExclusiveLogLock {
                try appendPlaintextDataLocked(data)
            }
            nextSequence += 1
        } catch {
            pendingWriteFailures += 1
            diagnose("plaintext_log_write_failed", error: error)
        }
    }

    private func appendPlaintextDataLocked(_ data: Data) throws {
        var pathStat = stat()
        let currentSize: UInt64
        if Darwin.lstat(plaintextLogURL.path, &pathStat) == 0 {
            let fileType = pathStat.st_mode & S_IFMT
            if fileType == S_IFLNK {
                closePlaintextDescriptor()
                throw POSIXError(.ELOOP)
            }
            if fileType == S_IFDIR {
                closePlaintextDescriptor()
                throw POSIXError(.EISDIR)
            }
            guard fileType == S_IFREG else {
                closePlaintextDescriptor()
                throw POSIXError(.EINVAL)
            }
            if plaintextDescriptor >= 0 &&
                (pathStat.st_ino != plaintextInode || pathStat.st_dev != plaintextDevice)
            {
                closePlaintextDescriptor()
            }
            currentSize = UInt64(max(0, pathStat.st_size))
        } else if errno == ENOENT {
            closePlaintextDescriptor()
            currentSize = 0
        } else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }

        let (projectedSize, overflow) = currentSize.addingReportingOverflow(UInt64(data.count))
        if currentSize > 0 && (overflow || projectedSize > plaintextMaximumFileSize) {
            if plaintextDescriptor >= 0 {
                _ = Darwin.fchmod(plaintextDescriptor, mode_t(S_IRUSR | S_IWUSR))
                closePlaintextDescriptor()
            } else {
                let modeDescriptor = Darwin.open(
                    plaintextLogURL.path,
                    O_RDONLY | O_CLOEXEC | O_NOFOLLOW
                )
                if modeDescriptor >= 0 {
                    defer { _ = Darwin.close(modeDescriptor) }
                    var modeStat = stat()
                    if Darwin.fstat(modeDescriptor, &modeStat) == 0 &&
                        (modeStat.st_mode & S_IFMT) == S_IFREG
                    {
                        _ = Darwin.fchmod(modeDescriptor, mode_t(S_IRUSR | S_IWUSR))
                    }
                }
            }
            if Darwin.unlink(plaintextBackupLogURL.path) != 0 && errno != ENOENT {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            guard Darwin.rename(plaintextLogURL.path, plaintextBackupLogURL.path) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }

        if plaintextDescriptor < 0 {
            var descriptor = Darwin.open(
                plaintextLogURL.path,
                O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC | O_NOFOLLOW,
                mode_t(S_IRUSR | S_IWUSR)
            )
            if descriptor < 0 && errno == ENOENT {
                try ensureLogDirectoryExists()
                descriptor = Darwin.open(
                    plaintextLogURL.path,
                    O_CREAT | O_WRONLY | O_APPEND | O_CLOEXEC | O_NOFOLLOW,
                    mode_t(S_IRUSR | S_IWUSR)
                )
            }
            guard descriptor >= 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            _ = Darwin.fchmod(descriptor, mode_t(S_IRUSR | S_IWUSR))
            var fdStat = stat()
            guard Darwin.fstat(descriptor, &fdStat) == 0 else {
                let errorCode = errno
                _ = Darwin.close(descriptor)
                throw POSIXError(POSIXErrorCode(rawValue: errorCode) ?? .EIO)
            }
            guard (fdStat.st_mode & S_IFMT) == S_IFREG else {
                _ = Darwin.close(descriptor)
                throw POSIXError(.EINVAL)
            }
            plaintextDescriptor = descriptor
            plaintextInode = fdStat.st_ino
            plaintextDevice = fdStat.st_dev
        }

        do {
            try writeAll(data, toDescriptor: plaintextDescriptor)
        } catch {
            closePlaintextDescriptor()
            throw error
        }
    }

    private func ensureLockDescriptor() throws -> Int32 {
        if lockDescriptor >= 0 {
            return lockDescriptor
        }
        var descriptor = Darwin.open(
            lockURL.path,
            O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW,
            mode_t(S_IRUSR | S_IWUSR)
        )
        if descriptor < 0 && errno == ENOENT {
            try ensureLogDirectoryExists()
            descriptor = Darwin.open(
                lockURL.path,
                O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW,
                mode_t(S_IRUSR | S_IWUSR)
            )
        }
        guard descriptor >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard Darwin.fchmod(descriptor, mode_t(S_IRUSR | S_IWUSR)) == 0 else {
            let errorCode = errno
            _ = Darwin.close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: errorCode) ?? .EIO)
        }
        var fdStat = stat()
        guard Darwin.fstat(descriptor, &fdStat) == 0 else {
            let errorCode = errno
            _ = Darwin.close(descriptor)
            throw POSIXError(POSIXErrorCode(rawValue: errorCode) ?? .EIO)
        }
        guard (fdStat.st_mode & S_IFMT) == S_IFREG else {
            _ = Darwin.close(descriptor)
            throw POSIXError(.EINVAL)
        }
        lockDescriptor = descriptor
        lockInode = fdStat.st_ino
        lockDevice = fdStat.st_dev
        return descriptor
    }

    private func withExclusiveLogLock<T>(_ operation: () throws -> T) throws -> T {
        let maxAttempts = 4
        for _ in 0..<maxAttempts {
            let descriptor = try ensureLockDescriptor()
            var acquired = false
            var needsRetry = false
            while !acquired {
                if flock(descriptor, LOCK_EX) == 0 {
                    acquired = true
                    break
                }
                let errorCode = errno
                if errorCode == EINTR { continue }
                if errorCode == EBADF {
                    closeLockDescriptor()
                    needsRetry = true
                    break
                }
                throw POSIXError(POSIXErrorCode(rawValue: errorCode) ?? .EIO)
            }
            if needsRetry {
                continue
            }

            var pathStat = stat()
            if Darwin.lstat(lockURL.path, &pathStat) == 0 {
                let fileType = pathStat.st_mode & S_IFMT
                if fileType == S_IFLNK {
                    _ = flock(descriptor, LOCK_UN)
                    closeLockDescriptor()
                    throw POSIXError(.ELOOP)
                }
                guard fileType == S_IFREG else {
                    _ = flock(descriptor, LOCK_UN)
                    closeLockDescriptor()
                    throw POSIXError(.EINVAL)
                }
                if pathStat.st_ino == lockInode && pathStat.st_dev == lockDevice {
                    defer { _ = flock(descriptor, LOCK_UN) }
                    return try operation()
                }
                _ = flock(descriptor, LOCK_UN)
                closeLockDescriptor()
                continue
            }

            let lstatError = errno
            _ = flock(descriptor, LOCK_UN)
            closeLockDescriptor()
            if lstatError == ENOENT {
                continue
            }
            throw POSIXError(POSIXErrorCode(rawValue: lstatError) ?? .EIO)
        }
        throw POSIXError(.EAGAIN)
    }

    private func fileSize(at url: URL) -> UInt64 {
        var fileStat = stat()
        guard Darwin.lstat(url.path, &fileStat) == 0 else { return 0 }
        return UInt64(max(0, fileStat.st_size))
    }

    private func diagnose(_ operation: String, error: Error? = nil) {
        if let error {
            reportFailure("\(operation) \(Self.errorFields(error))")
        } else {
            reportFailure(operation)
        }
    }

    static func singleLine(_ message: String) -> String {
        var hasControlOrNewline = false
        var hasNonASCII = false
        for byte in message.utf8 {
            if byte >= 0x80 {
                hasNonASCII = true
                break
            }
            if byte < 0x20 || byte == 0x7F {
                hasControlOrNewline = true
            }
        }
        if !hasNonASCII {
            if !hasControlOrNewline {
                return message
            }
            var bytes = Array(message.utf8)
            for index in bytes.indices {
                let byte = bytes[index]
                if byte < 0x20 || byte == 0x7F {
                    bytes[index] = 0x20
                }
            }
            return String(decoding: bytes, as: UTF8.self)
        }
        var needsReplacement = false
        for scalar in message.unicodeScalars {
            let value = scalar.value
            if value < 0x20 || value == 0x7F || (value >= 0x80 && Self.controlOrNewlineScalars.contains(scalar)) {
                needsReplacement = true
                break
            }
        }
        if !needsReplacement {
            return message
        }
        var scalars = String.UnicodeScalarView()
        scalars.reserveCapacity(message.unicodeScalars.count)
        for scalar in message.unicodeScalars {
            let value = scalar.value
            if value < 0x20 || value == 0x7F || (value >= 0x80 && Self.controlOrNewlineScalars.contains(scalar)) {
                scalars.append(Unicode.Scalar(0x20))
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }

    private static func dayIdentifier(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    private static func plaintextLogURL(for encryptedURL: URL) -> URL {
        if encryptedURL.lastPathComponent.hasPrefix("sayall.app-") {
            return encryptedURL.deletingLastPathComponent()
                .appendingPathComponent("runtime.log")
        }
        return encryptedURL.deletingPathExtension().appendingPathExtension("log")
    }
}

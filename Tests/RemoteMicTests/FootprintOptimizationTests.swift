import AppKit
import Foundation
import Testing
@testable import RemoteMic

@Suite("Footprint optimizations", .serialized)
struct FootprintOptimizationTests {
    private func makeTempDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SayAllFootprintTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func makePNGData(width: Int = 4, height: Int = 4) throws -> Data {
        let rep = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: width,
            pixelsHigh: height,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        return try #require(rep.representation(using: .png, properties: [:]))
    }

    private func makeApprovedEvent(_ id: String = "footprint") throws -> PublicDiagnosticEvent {
        try #require(PublicDiagnosticEvent(
            operationID: id,
            component: "settings",
            action: "load",
            phase: "failed",
            result: "defaults_applied",
            reason: "remote_profiles_data_corrupted",
            source: "app"
        ))
    }

    private func isoDate(_ value: String) throws -> Date {
        try #require(ISO8601DateFormatter().date(from: value))
    }

    // MARK: - ImageResourceCache

    @Test @MainActor func imageResourceCacheReusesDecodedImageAndEvictsOnClear() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let imageURL = root.appendingPathComponent("sample.png")
        try makePNGData(width: 8, height: 6).write(to: imageURL)

        let cache = ImageResourceCache(countLimit: 8, totalCostLimit: 1024 * 1024)
        let first = try #require(cache.image(at: imageURL))
        let second = try #require(cache.image(at: imageURL))
        #expect(first === second)
        #expect(ImageResourceCache.estimatedMemoryCost(for: first) >= 8 * 6 * 4)

        cache.removeAll()
        let third = try #require(cache.image(at: imageURL))
        #expect(first !== third)

        ImageResourceCache.clearCache()
        let sharedFirst = try #require(ImageResourceCache.image(at: imageURL))
        let sharedSecond = try #require(ImageResourceCache.image(at: imageURL))
        #expect(sharedFirst === sharedSecond)

        ImageResourceCache.clearCache()
        let sharedThird = try #require(ImageResourceCache.image(at: imageURL))
        #expect(sharedFirst !== sharedThird)
        ImageResourceCache.clearCache()
    }

    @Test @MainActor func imageResourceCacheDoesNotNegativelyCacheMissingFiles() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let imageURL = root.appendingPathComponent("appears-later.png")
        let cache = ImageResourceCache(countLimit: 4, totalCostLimit: 1024 * 1024)
        #expect(cache.image(at: imageURL) == nil)

        try makePNGData(width: 2, height: 2).write(to: imageURL)
        #expect(cache.image(at: imageURL) != nil)
    }

    @Test @MainActor func imageResourceCacheHandlesNonFiniteAndHugeSizesAndClampsLimits() throws {
        // Test dimension clamping directly without passing invalid sizes into AppKit NSImage(size:).
        #expect(ImageResourceCache.clampedPositiveDimension(.nan) == 1)
        #expect(ImageResourceCache.clampedPositiveDimension(.signalingNaN) == 1)
        #expect(ImageResourceCache.clampedPositiveDimension(CGFloat.infinity) == 1)
        #expect(ImageResourceCache.clampedPositiveDimension(-CGFloat.infinity) == 1)
        #expect(ImageResourceCache.clampedPositiveDimension(-5) == 1)
        #expect(ImageResourceCache.clampedPositiveDimension(-0.0) == 1)
        #expect(ImageResourceCache.clampedPositiveDimension(0) == 1)
        #expect(ImageResourceCache.clampedPositiveDimension(0.5) == 1)
        #expect(ImageResourceCache.clampedPositiveDimension(1.0) == 1)
        #expect(ImageResourceCache.clampedPositiveDimension(1.2) == 2)
        let largestBelowIntMax = Double(Int.max).nextDown
        #expect(
            ImageResourceCache.clampedPositiveDimension(CGFloat(largestBelowIntMax))
                == Int(largestBelowIntMax)
        )
        #expect(ImageResourceCache.clampedPositiveDimension(CGFloat(Double(Int.max))) == Int.max)
        #expect(ImageResourceCache.clampedPositiveDimension(1e30) == Int.max)
        #expect(ImageResourceCache.clampedPositiveDimension(CGFloat.greatestFiniteMagnitude) == Int.max)

        // Test fallback size-based cost estimation directly across non-finite, negative, and huge sizes.
        #expect(
            ImageResourceCache.estimatedMemoryCost(forSize: NSSize(width: CGFloat.nan, height: CGFloat.nan)) == 4
        )
        #expect(
            ImageResourceCache.estimatedMemoryCost(forSize: NSSize(width: CGFloat.infinity, height: 10)) == 40
        )
        #expect(
            ImageResourceCache.estimatedMemoryCost(forSize: NSSize(width: -5, height: -CGFloat.infinity)) == 4
        )
        #expect(
            ImageResourceCache.estimatedMemoryCost(forSize: NSSize(width: 1e30, height: 1e30)) == Int.max
        )
        #expect(
            ImageResourceCache.estimatedMemoryCost(forSize: NSSize(width: CGFloat(Double(Int.max)), height: 2))
                == Int.max
        )

        // Test NSImage fallback path using only valid AppKit NSImage sizes.
        let emptyImage = NSImage(size: NSSize(width: 0, height: 0))
        let tenByTenImage = NSImage(size: NSSize(width: 10, height: 10))
        #expect(ImageResourceCache.estimatedMemoryCost(for: emptyImage) == 4)
        #expect(ImageResourceCache.estimatedMemoryCost(for: tenByTenImage) == 400)

        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let imageURL = root.appendingPathComponent("clamped.png")
        try makePNGData(width: 4, height: 4).write(to: imageURL)

        let zeroCache = ImageResourceCache(countLimit: 0, totalCostLimit: 0)
        #expect(zeroCache.countLimit == 1)
        #expect(zeroCache.totalCostLimit == 1)
        #expect(zeroCache.image(at: imageURL) != nil)

        let negativeCache = ImageResourceCache(countLimit: -5, totalCostLimit: -100)
        #expect(negativeCache.countLimit == 1)
        #expect(negativeCache.totalCostLimit == 1)

        let singleItemCache = ImageResourceCache(countLimit: 0, totalCostLimit: 1024 * 1024)
        #expect(singleItemCache.countLimit == 1)
        #expect(singleItemCache.totalCostLimit == 1024 * 1024)
        let first = try #require(singleItemCache.image(at: imageURL))
        let second = try #require(singleItemCache.image(at: imageURL))
        #expect(first === second)
    }

    // MARK: - AppLogger

    @Test func appLoggerSingleLineFastPathsMatchControlAndUnicodeSemantics() {
        let printableASCII = "BLE SCANNING state=ok count=42"
        #expect(AppLogger.singleLine(printableASCII) == printableASCII)
        #expect(AppLogger.singleLine("") == "")

        let asciiWithControls = "a\nb\rc\td\u{0000}e\u{007F}f"
        #expect(AppLogger.singleLine(asciiWithControls) == "a b c d e f")

        let cleanUnicode = "无线麦 SayAll 状态正常"
        #expect(AppLogger.singleLine(cleanUnicode) == cleanUnicode)

        let unicodeWithSeparators = "first\n中文\u{2028}second\u{2029}third\u{0085}end\t\u{0000}"
        #expect(AppLogger.singleLine(unicodeWithSeparators) == "first 中文 second third end  ")
    }

    @Test func appLoggerPlaintextRotatesAtCapWithRestrictedPermissionsAndSingleBackup() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let logURL = root.appendingPathComponent("runtime.rmlog")
        let plaintextURL = root.appendingPathComponent("runtime.log")
        let backupURL = root.appendingPathComponent("runtime.log.1")
        let secondBackupURL = root.appendingPathComponent("runtime.log.2")
        let limit: UInt64 = 300

        let logger = AppLogger(
            logURL: logURL,
            metadata: .init(processID: 4242, version: "2.0", build: "100"),
            plaintextMaximumFileSize: limit,
            publicKeyDataProvider: { nil }
        )

        for index in 0..<8 {
            logger.write("LINE index=\(index) payload=abcdefghij")
        }
        logger.flush()

        #expect(FileManager.default.fileExists(atPath: plaintextURL.path))
        #expect(FileManager.default.fileExists(atPath: backupURL.path))
        #expect(!FileManager.default.fileExists(atPath: secondBackupURL.path))

        for target in [plaintextURL, backupURL] {
            let attrs = try FileManager.default.attributesOfItem(atPath: target.path)
            #expect((attrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        }

        let activeAttrs = try FileManager.default.attributesOfItem(atPath: plaintextURL.path)
        let activeSize = (activeAttrs[.size] as? NSNumber)?.uint64Value ?? 0
        #expect(activeSize > 0 && activeSize <= limit)

        let activeText = try String(contentsOf: plaintextURL, encoding: .utf8)
        let backupText = try String(contentsOf: backupURL, encoding: .utf8)
        #expect(activeText.contains("LINE index=7"))
        #expect(!backupText.isEmpty)
        #expect(!backupText.contains("LINE index=7"))

        for index in 0..<6 {
            logger.write("SECOND_BATCH index=\(index) payload=abcdefghij")
        }
        logger.flush()

        #expect(!FileManager.default.fileExists(atPath: secondBackupURL.path))
        let updatedActiveText = try String(contentsOf: plaintextURL, encoding: .utf8)
        #expect(updatedActiveText.contains("SECOND_BATCH index=5"))
    }

    @Test func appLoggerPlaintextRejectsSymlinkRecoversFromReplacementAndReacquiresUnlinkedLock() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let logURL = root.appendingPathComponent("runtime.rmlog")
        let plaintextURL = root.appendingPathComponent("runtime.log")
        let lockURL = root.appendingPathComponent(".sayall-diagnostic-log.lock")
        let sentinelURL = root.appendingPathComponent("sentinel.txt")
        try "sentinel-untouched".write(to: sentinelURL, atomically: true, encoding: .utf8)

        let failures = LockedList<String>()
        let loggerA = AppLogger(
            logURL: logURL,
            metadata: .init(processID: 1001, version: "2.0", build: "100"),
            plaintextMaximumFileSize: 1_000_000,
            reportFailure: { failures.append($0) },
            publicKeyDataProvider: { nil }
        )
        loggerA.write("INITIAL_RECORD")
        loggerA.flush()
        #expect(FileManager.default.fileExists(atPath: plaintextURL.path))
        #expect(FileManager.default.fileExists(atPath: lockURL.path))

        // Replace runtime.log with a symlink: writes must be rejected with ELOOP without touching target.
        try FileManager.default.removeItem(at: plaintextURL)
        try FileManager.default.createSymbolicLink(at: plaintextURL, withDestinationURL: sentinelURL)
        loggerA.write("MUST_NOT_FOLLOW_SYMLINK")
        loggerA.flush()

        #expect(try String(contentsOf: sentinelURL, encoding: .utf8) == "sentinel-untouched")
        #expect(failures.snapshot().contains { $0.contains("plaintext_log_write_failed") })

        // Replace with a brand-new regular file (new inode): logger must detect inode change and recover.
        try FileManager.default.removeItem(at: plaintextURL)
        try "EXTERNAL_SEED\n".write(to: plaintextURL, atomically: true, encoding: .utf8)
        loggerA.write("RECOVERED_AFTER_INODE_CHANGE")
        loggerA.flush()

        let recoveredText = try String(contentsOf: plaintextURL, encoding: .utf8)
        #expect(recoveredText.contains("RECOVERED_AFTER_INODE_CHANGE"))
        let recoveredAttrs = try FileManager.default.attributesOfItem(atPath: plaintextURL.path)
        #expect((recoveredAttrs[.posixPermissions] as? NSNumber)?.intValue == 0o600)

        // Replace .sayall-diagnostic-log.lock with a symlink: writes must be rejected with ELOOP
        // without touching the sentinel target, and writes must recover once the symlink is removed.
        let failureCountBeforeLockSymlink = failures.snapshot().count
        try FileManager.default.removeItem(at: lockURL)
        try FileManager.default.createSymbolicLink(at: lockURL, withDestinationURL: sentinelURL)
        loggerA.write("LOCK_SYMLINK_REJECTED")
        loggerA.flush()

        #expect(try String(contentsOf: sentinelURL, encoding: .utf8) == "sentinel-untouched")
        let failuresAfterLockSymlink = failures.snapshot()
        #expect(failuresAfterLockSymlink.count > failureCountBeforeLockSymlink)
        #expect(
            failuresAfterLockSymlink
                .dropFirst(failureCountBeforeLockSymlink)
                .contains { $0.contains("plaintext_log_write_failed") }
        )
        #expect(!(try String(contentsOf: plaintextURL, encoding: .utf8)).contains("LOCK_SYMLINK_REJECTED"))

        try FileManager.default.removeItem(at: lockURL)
        loggerA.write("RECOVERED_AFTER_LOCK_SYMLINK")
        loggerA.flush()
        #expect((try String(contentsOf: plaintextURL, encoding: .utf8)).contains("RECOVERED_AFTER_LOCK_SYMLINK"))
        #expect(FileManager.default.fileExists(atPath: lockURL.path))

        // Second logger sharing the same lock file: externally unlink the lock file, then write concurrently.
        let loggerB = AppLogger(
            logURL: logURL,
            metadata: .init(processID: 1002, version: "2.0", build: "100"),
            plaintextMaximumFileSize: 1_000_000,
            publicKeyDataProvider: { nil }
        )
        loggerB.write("LOGGER_B_READY")
        loggerB.flush()

        try FileManager.default.removeItem(at: lockURL)
        #expect(!FileManager.default.fileExists(atPath: lockURL.path))

        let group = DispatchGroup()
        let queueA = DispatchQueue(label: "test.applogger.lock.a")
        let queueB = DispatchQueue(label: "test.applogger.lock.b")

        group.enter()
        queueA.async {
            for idx in 0..<25 {
                loggerA.write("CONCURRENT_A_\(idx)")
            }
            loggerA.flush()
            group.leave()
        }

        group.enter()
        queueB.async {
            for idx in 0..<25 {
                loggerB.write("CONCURRENT_B_\(idx)")
            }
            loggerB.flush()
            group.leave()
        }

        #expect(group.wait(timeout: .now() + 5.0) == .success)
        #expect(FileManager.default.fileExists(atPath: lockURL.path))

        let finalText = try String(contentsOf: plaintextURL, encoding: .utf8)
        for idx in 0..<25 {
            #expect(finalText.contains("CONCURRENT_A_\(idx)"))
            #expect(finalText.contains("CONCURRENT_B_\(idx)"))
        }
    }

    // MARK: - PublicDiagnosticEventStore

    @Test func publicDiagnosticEventStoreDebouncesAppendsAndPersistsOnFlushAndAcknowledge() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("Diagnostics/public-events.json")
        let first = try makeApprovedEvent("first")
        let second = try makeApprovedEvent("second")
        let third = try makeApprovedEvent("third")
        let fourth = try makeApprovedEvent("fourth")

        let store = PublicDiagnosticEventStore(
            fileURL: storeURL,
            persistenceDebounceInterval: 10.0
        )
        try store.append(first)
        try store.append(second)
        try store.append(third)

        #expect(store.pending() == [first, second, third])
        #expect(!FileManager.default.fileExists(atPath: storeURL.path))

        try store.flush()
        #expect(FileManager.default.fileExists(atPath: storeURL.path))
        for (target, mode) in [(storeURL, 0o600), (storeURL.deletingLastPathComponent(), 0o700)] {
            let attributes = try FileManager.default.attributesOfItem(atPath: target.path)
            #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == mode)
        }
        #expect(PublicDiagnosticEventStore(fileURL: storeURL).pending() == [first, second, third])

        try store.acknowledge([first, second])
        #expect(PublicDiagnosticEventStore(fileURL: storeURL).pending() == [third])

        try store.append(fourth)
        try store.flushNow()
        #expect(PublicDiagnosticEventStore(fileURL: storeURL).pending() == [third, fourth])
    }

    @Test func appLoggerFlushForwardsToDebouncedPublicDiagnosticEventStore() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let storeURL = root.appendingPathComponent("Diagnostics/public-events.json")
        let expected = try makeApprovedEvent("logger-flush")
        let store = PublicDiagnosticEventStore(
            fileURL: storeURL,
            persistenceDebounceInterval: 10.0
        )
        let logger = AppLogger(
            logURL: root.appendingPathComponent("runtime.rmlog"),
            publicKeyDataProvider: { nil },
            publicEventStore: store
        )

        logger.record(expected)
        logger.flush()

        #expect(PublicDiagnosticEventStore(fileURL: storeURL).pending() == [expected])
    }

    @Test func publicDiagnosticEventStoreFlushesOnDeinitAndReportsPersistenceErrors() throws {
        let root = try makeTempDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let deinitURL = root.appendingPathComponent("Diagnostics/deinit-events.json")
        let expected = try makeApprovedEvent("deinit-flush")
        do {
            let store = PublicDiagnosticEventStore(
                fileURL: deinitURL,
                persistenceDebounceInterval: 60.0
            )
            try store.append(expected)
            #expect(!FileManager.default.fileExists(atPath: deinitURL.path))
        }
        #expect(FileManager.default.fileExists(atPath: deinitURL.path))
        #expect(PublicDiagnosticEventStore(fileURL: deinitURL).pending() == [expected])

        // Regular file blocks creating a parent directory at the same path -> debounced persist fails.
        let blockerFileURL = root.appendingPathComponent("not-a-directory")
        try Data("block".utf8).write(to: blockerFileURL)
        let unwritableURL = blockerFileURL.appendingPathComponent("events.json")
        let errorSemaphore = DispatchSemaphore(value: 0)
        let recordedErrors = LockedList<String>()

        let failingStore = PublicDiagnosticEventStore(
            fileURL: unwritableURL,
            persistenceDebounceInterval: 0.02,
            onPersistenceError: { error in
                recordedErrors.append(String(describing: error))
                errorSemaphore.signal()
            }
        )
        try withExtendedLifetime(failingStore) {
            try failingStore.append(try makeApprovedEvent("error-callback"))
            #expect(errorSemaphore.wait(timeout: .now() + 2.0) == .success)
            #expect(!recordedErrors.snapshot().isEmpty)
        }
    }

    // MARK: - LocalUsageLedger

    @Test func localUsageLedgerDebouncesButtonWritesAndCoalescesWithVoiceLifecycle() throws {
        let suiteName = "RemoteMicTests.FootprintOptimization.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let start = try isoDate("2026-10-20T01:00:00Z")
        let ledger = LocalUsageLedger(
            defaults: defaults,
            buttonCount: 0,
            voiceDuration: 0,
            longestVoice: 0,
            now: start,
            persistenceDebounceInterval: 10.0
        )
        let initialData = try #require(defaults.data(forKey: LocalUsageLedger.storageKey))

        for offset in 0..<10 {
            ledger.recordButton(at: start.addingTimeInterval(Double(offset)))
        }

        #expect(ledger.archive?.lifetime.button_count == 10)
        #expect(defaults.data(forKey: LocalUsageLedger.storageKey) == initialData)

        ledger.flush()
        let flushedData = try #require(defaults.data(forKey: LocalUsageLedger.storageKey))
        let flushedArchive = try JSONDecoder().decode(LocalUsageArchive.self, from: flushedData)
        #expect(flushedArchive.lifetime.button_count == 10)

        let voiceStart = start.addingTimeInterval(20)
        ledger.recordButton(at: voiceStart)
        ledger.beginVoice(at: voiceStart)

        let beganData = try #require(defaults.data(forKey: LocalUsageLedger.storageKey))
        let beganArchive = try JSONDecoder().decode(LocalUsageArchive.self, from: beganData)
        #expect(beganArchive.lifetime.button_count == 11)
        #expect(beganArchive.open_session_day == "2026-10-20")

        ledger.recordSamples(32_000, endingAt: voiceStart.addingTimeInterval(2))
        #expect(defaults.data(forKey: LocalUsageLedger.storageKey) == beganData)

        let effectiveDuration = ledger.finishVoice(
            fallbackDuration: 5,
            startedAt: voiceStart,
            endedAt: voiceStart.addingTimeInterval(3)
        )
        #expect(effectiveDuration == 2)

        let finishedData = try #require(defaults.data(forKey: LocalUsageLedger.storageKey))
        let finishedArchive = try JSONDecoder().decode(LocalUsageArchive.self, from: finishedData)
        #expect(finishedArchive.open_session_day == nil)
        #expect(finishedArchive.lifetime.button_count == 11)
        #expect(finishedArchive.lifetime.voice_duration_ms == 2_000)
        #expect(finishedArchive.lifetime.voice_session_count == 1)
    }

    @Test func localUsageLedgerCachedCalendarAndDayBoundsHandleMidnightSplits() throws {
        #expect(LocalUsageLedger.calendar.timeZone.identifier == "Asia/Shanghai")

        let beforeMidnight = try isoDate("2026-10-20T15:59:59Z")
        let atMidnight = try isoDate("2026-10-20T16:00:00Z")
        let afterMidnight = try isoDate("2026-10-20T16:00:01Z")

        #expect(LocalUsageLedger.day(beforeMidnight) == "2026-10-20")
        #expect(LocalUsageLedger.day(beforeMidnight.addingTimeInterval(-30)) == "2026-10-20")
        #expect(LocalUsageLedger.day(atMidnight) == "2026-10-21")
        #expect(LocalUsageLedger.day(afterMidnight) == "2026-10-21")
        #expect(LocalUsageLedger.day(beforeMidnight) == "2026-10-20")

        let suiteName = "RemoteMicTests.FootprintOptimization.Midnight.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let ledger = LocalUsageLedger(
            defaults: defaults,
            buttonCount: 0,
            voiceDuration: 0,
            longestVoice: 0,
            now: beforeMidnight,
            persistenceDebounceInterval: 0
        )
        ledger.beginVoice(at: beforeMidnight)
        ledger.recordSamples(32_000, endingAt: afterMidnight)
        let duration = ledger.finishVoice(
            fallbackDuration: 10,
            startedAt: beforeMidnight,
            endedAt: afterMidnight
        )
        #expect(duration == 2)
        #expect(ledger.archive?.days["2026-10-20"]?.voice_duration_ms == 1_000)
        #expect(ledger.archive?.days["2026-10-21"]?.voice_duration_ms == 1_000)
    }

    @Test func localUsageLedgerUpdatesInMemoryStateImmediatelyAndFlushesOnTerminationAndDeinit() throws {
        let suiteName = "RemoteMicTests.FootprintOptimization.Lifecycle.\(UUID().uuidString)"
        let defaults = try #require(TestUserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let center = NotificationCenter()
        let day1 = try isoDate("2026-10-01T01:00:00Z")
        let day21 = try isoDate("2026-10-21T01:00:00Z")

        let ledger = LocalUsageLedger(
            defaults: defaults,
            buttonCount: 0,
            voiceDuration: 0,
            longestVoice: 0,
            now: day1,
            persistenceDebounceInterval: 60.0,
            notificationCenter: center
        )
        try withExtendedLifetime(ledger) {
            ledger.recordButton(at: day1)
            ledger.flush()
            let persistedAfterDay1 = try #require(defaults.data(forKey: LocalUsageLedger.storageKey))

            // Recording on a later day eagerly updates in-memory last_observed_day and prunes expired days
            // while keeping UserDefaults serialization deferred.
            ledger.recordButton(at: day21)
            #expect(ledger.archive?.last_observed_day == "2026-10-21")
            #expect(ledger.archive?.days["2026-10-01"] == nil)
            #expect(ledger.archive?.days["2026-10-21"]?.button_count == 1)
            #expect(defaults.data(forKey: LocalUsageLedger.storageKey) == persistedAfterDay1)

            // Termination notification flushes pending debounced writes immediately.
            center.post(name: NSNotification.Name("NSApplicationWillTerminateNotification"), object: nil)
            let persistedAfterTerminate = try #require(defaults.data(forKey: LocalUsageLedger.storageKey))
            let terminatedArchive = try JSONDecoder().decode(LocalUsageArchive.self, from: persistedAfterTerminate)
            #expect(terminatedArchive.last_observed_day == "2026-10-21")
            #expect(terminatedArchive.lifetime.button_count == 2)
            #expect(terminatedArchive.days["2026-10-01"] == nil)
        }

        // Deinit flushes any remaining pending debounced button writes.
        do {
            let scopedLedger = LocalUsageLedger(
                defaults: defaults,
                buttonCount: 0,
                voiceDuration: 0,
                longestVoice: 0,
                now: day21,
                persistenceDebounceInterval: 60.0,
                notificationCenter: center
            )
            let beforeDeinitWrite = try #require(defaults.data(forKey: LocalUsageLedger.storageKey))
            scopedLedger.recordButton(at: day21.addingTimeInterval(30))
            #expect(defaults.data(forKey: LocalUsageLedger.storageKey) == beforeDeinitWrite)
        }

        let persistedAfterDeinit = try #require(defaults.data(forKey: LocalUsageLedger.storageKey))
        let deinitArchive = try JSONDecoder().decode(LocalUsageArchive.self, from: persistedAfterDeinit)
        #expect(deinitArchive.lifetime.button_count == 3)
    }

    // MARK: - OnboardingView Timer Gating

    @Test func onboardingRuntimeRefreshPolicyMatchesActiveStepsAndSources() {
        let physicalSources: Set<OnboardingControlSource> = [
            .xiaomiRemote,
            .siriRemote,
            .chromecastRemote,
        ]
        for step in OnboardingStep.allCases {
            for source in OnboardingControlSource.allCases {
                let actual = OnboardingRuntimeRefreshPolicy.shouldPollRuntime(step: step, source: source)
                switch step {
                case .voiceTool, .voiceTest:
                    #expect(actual == true)
                case .remote, .controls:
                    #expect(actual == physicalSources.contains(source))
                case .welcome, .remoteAvailability, .controlMethod, .permissions, .audio, .complete:
                    #expect(actual == false)
                }
            }
        }
    }

    @Test func onboardingViewGatesTimersOnVisibilityAndRuntimePolicy() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let viewSource = try String(
            contentsOf: root.appendingPathComponent("Sources/RemoteMic/OnboardingView.swift"),
            encoding: .utf8
        )

        #expect(viewSource.contains("@State private var isOnboardingVisible = false"))
        #expect(viewSource.contains("isOnboardingVisible = true"))
        #expect(viewSource.contains("isOnboardingVisible = false"))
        #expect(viewSource.contains("if isOnboardingVisible {"))
        #expect(viewSource.contains("if shouldRunRuntimeRefreshTimer {"))
        #expect(viewSource.contains("OnboardingRuntimeRefreshPolicy.shouldPollRuntime("))
        #expect(viewSource.contains("OnboardingPermissionTimerHolder"))
        #expect(viewSource.contains("OnboardingRuntimeTimerHolder"))
        #expect(viewSource.contains("OnboardingPermissionTimerView"))
        #expect(viewSource.contains("OnboardingRuntimeTimerView"))
        #expect(viewSource.contains("@StateObject private var timerHolder = OnboardingPermissionTimerHolder()"))
        #expect(viewSource.contains("@StateObject private var timerHolder = OnboardingRuntimeTimerHolder()"))
    }

    // MARK: - BluetoothLifecycle

    @Test func bluetoothFastPathNameMatchersMatchReferenceSemantics() {
        for approved in VoiceRemoteCatalog.adoptedAdvertisedNames {
            #expect(XiaomiVoiceRemoteNameMatcher.recognizedName(approved) == approved)
            #expect(XiaomiVoiceRemoteNameMatcher.recognizedName("  \(approved.uppercased())\t") == approved)
            #expect(XiaomiVoiceRemoteNameMatcher.recognizedName("\u{00A0}\(approved)\n") == approved)
        }
        #expect(XiaomiVoiceRemoteNameMatcher.recognizedName(nil) == nil)
        #expect(XiaomiVoiceRemoteNameMatcher.recognizedName("") == nil)
        #expect(XiaomiVoiceRemoteNameMatcher.recognizedName("   \t\n") == nil)
        #expect(XiaomiVoiceRemoteNameMatcher.recognizedName("AirPods Pro") == nil)
        #expect(XiaomiVoiceRemoteNameMatcher.recognizedName("Apple Watch") == nil)
        #expect(XiaomiVoiceRemoteNameMatcher.recognizedName("随机蓝牙设备") == nil)

        #expect(ForeignVoiceRemoteProduct.rejectedName("Chromecast") == "chromecast")
        #expect(ForeignVoiceRemoteProduct.rejectedName("  Chromecast_Remote ") == "chromecast remote")
        #expect(ForeignVoiceRemoteProduct.rejectedName("---G10") == "g10")
        #expect(ForeignVoiceRemoteProduct.rejectedName("_Remote-G10") == "remote g10")
        #expect(ForeignVoiceRemoteProduct.rejectedName("\u{00A0}Chromecast 遥控器") == "chromecast 遥控器")
        #expect(ForeignVoiceRemoteProduct.rejectedName(nil) == nil)
        #expect(ForeignVoiceRemoteProduct.rejectedName("___") == nil)
        #expect(ForeignVoiceRemoteProduct.rejectedName("MI RC") == nil)
        #expect(ForeignVoiceRemoteProduct.rejectedName("AirPods Pro") == nil)
        #expect(ForeignVoiceRemoteProduct.rejectedName("小米蓝牙语音遥控器") == nil)

        let id = UUID()
        #expect(!BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: id,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: "AirPods Pro",
            peripheralName: "AirPods Pro"
        ))
        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: id,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: "MI RC",
            peripheralName: "MI RC"
        ))
        #expect(BluetoothDiscoveryScanPolicy.shouldInspect(
            identifier: id,
            targetIdentifier: nil,
            knownIdentifiers: [],
            advertisesVoiceService: false,
            advertisedName: "AirPods Pro",
            peripheralName: "Chromecast_Remote"
        ))
    }

    @Test func bluetoothScanRecoveryPolicyUsesTimeoutOnlyForSavedTargets() {
        #expect(!BluetoothScanRecoveryPolicy.shouldStartScanTimeout(hasSavedTarget: false))
        #expect(BluetoothScanRecoveryPolicy.shouldStartScanTimeout(hasSavedTarget: true))
        #expect(BluetoothScanRecoveryPolicy.scanWindow == 20)
    }

    // MARK: - RuntimePermissionPoll Adaptive Backoff

    @Test func runtimePermissionPollBackoffPolicyComputesEscalationLadder() {
        let base = HIDRemoteTiming.permissionPollMilliseconds
        #expect(RuntimePermissionPollBackoffPolicy.fixed.intervalMilliseconds(forStableGrantedPolls: 0) == base)
        #expect(RuntimePermissionPollBackoffPolicy.fixed.intervalMilliseconds(forStableGrantedPolls: 100) == base)

        let adaptive = RuntimePermissionPollBackoffPolicy.adaptive
        #expect(adaptive.intervalMilliseconds(forStableGrantedPolls: 0) == base)
        #expect(adaptive.intervalMilliseconds(forStableGrantedPolls: 2) == base)
        #expect(adaptive.intervalMilliseconds(forStableGrantedPolls: 3) == 5_000)
        #expect(adaptive.intervalMilliseconds(forStableGrantedPolls: 5) == 5_000)
        #expect(adaptive.intervalMilliseconds(forStableGrantedPolls: 6) == 10_000)
        #expect(adaptive.intervalMilliseconds(forStableGrantedPolls: 100) == 10_000)

        let sanitized = RuntimePermissionPollBackoffPolicy(intervalsMilliseconds: [0], stablePollsPerStep: 0)
        #expect(sanitized.intervalsMilliseconds == [base])
        #expect(sanitized.stablePollsPerStep == 1)
    }

    @Test func runtimePermissionPollAdaptiveEscalatesAndResetsAcrossEvents() {
        let scheduler = AdaptivePollTestScheduler()
        let center = NotificationCenter()
        let state = PollTestState()

        let poll = RuntimePermissionPoll(
            scheduler: scheduler,
            permissionEvaluator: {
                state.queryCount += 1
                return state.granted
            },
            logger: { _ in },
            backoffPolicy: .adaptive,
            observeAppActivation: true,
            notificationCenter: center
        )

        var delivered: [Bool] = []
        let primary = poll.subscribe { delivered.append($0) }
        #expect(poll.currentPollIntervalMilliseconds == 1_000)
        #expect(scheduler.scheduledIntervals == [1_000])

        // Missing permissions remain at 1s.
        for _ in 0..<6 { scheduler.fire() }
        #expect(poll.currentPollIntervalMilliseconds == 1_000)
        #expect(scheduler.scheduledIntervals == [1_000])
        #expect(delivered == [false])

        // Grant permission: initial change stays at 1s, then 3 stable polls -> 5s, 3 more -> 10s.
        state.granted = true
        scheduler.fire() // false -> true (change resets stable count to 0)
        #expect(poll.currentPollIntervalMilliseconds == 1_000)
        scheduler.fire() // stable 1
        scheduler.fire() // stable 2
        #expect(poll.currentPollIntervalMilliseconds == 1_000)
        scheduler.fire() // stable 3 -> 5s
        #expect(poll.currentPollIntervalMilliseconds == 5_000)
        scheduler.fire() // stable 4
        scheduler.fire() // stable 5
        #expect(poll.currentPollIntervalMilliseconds == 5_000)
        scheduler.fire() // stable 6 -> 10s
        #expect(poll.currentPollIntervalMilliseconds == 10_000)
        scheduler.fire() // stable 7 -> capped at 10s
        #expect(poll.currentPollIntervalMilliseconds == 10_000)
        #expect(scheduler.activeTaskCount == 1)

        // Revocation immediately drops back to 1s.
        state.granted = false
        scheduler.fire()
        #expect(poll.currentPollIntervalMilliseconds == 1_000)
        #expect(delivered == [false, true, false])

        // Re-escalate to 10s, then add a new subscriber -> immediate reset to 1s.
        state.granted = true
        for _ in 0..<7 { scheduler.fire() }
        #expect(poll.currentPollIntervalMilliseconds == 10_000)
        let secondary = poll.subscribeInputMonitoring { _ in }
        #expect(poll.currentPollIntervalMilliseconds == 1_000)
        secondary.cancel()

        // Re-escalate to 10s, then call refreshNow() -> immediate reset to 1s + immediate poll.
        for _ in 0..<6 { scheduler.fire() }
        #expect(poll.currentPollIntervalMilliseconds == 10_000)
        let queriesBeforeRefresh = state.queryCount
        poll.refreshNow()
        #expect(poll.currentPollIntervalMilliseconds == 1_000)
        #expect(state.queryCount == queriesBeforeRefresh + 1)

        // Re-escalate to 10s, then post didBecomeActiveNotification -> immediate reset to 1s + immediate poll.
        for _ in 0..<6 { scheduler.fire() }
        #expect(poll.currentPollIntervalMilliseconds == 10_000)
        let queriesBeforeActivation = state.queryCount
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        #expect(poll.currentPollIntervalMilliseconds == 1_000)
        #expect(state.queryCount == queriesBeforeActivation + 1)

        primary.cancel()
        #expect(scheduler.activeTaskCount == 0)
        #expect(poll.currentPollIntervalMilliseconds == 1_000)
    }

    @Test func runtimePermissionPollRemovesActivationObserverOnDeinitAndSharedIsAdaptive() {
        #expect(RuntimePermissionPoll.shared.backoffPolicy == .adaptive)

        let scheduler = AdaptivePollTestScheduler()
        let center = NotificationCenter()
        let state = PollTestState()
        state.granted = true

        do {
            let poll = RuntimePermissionPoll(
                scheduler: scheduler,
                permissionEvaluator: {
                    state.queryCount += 1
                    return state.granted
                },
                logger: { _ in },
                backoffPolicy: .adaptive,
                observeAppActivation: true,
                notificationCenter: center
            )
            let sub = poll.subscribe { _ in }
            scheduler.fire()
            sub.cancel()
        }

        let queriesAfterDeinit = state.queryCount
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        #expect(state.queryCount == queriesAfterDeinit)
        #expect(scheduler.activeTaskCount == 0)
    }

    @Test func runtimePermissionPollQueuesInFlightRefreshAndIgnoresStalePreResetBackoff() throws {
        let scheduler = AdaptivePollTestScheduler()
        let center = NotificationCenter()
        let pendingQueries = LockedList<(RuntimePermissionSnapshot) -> Void>()
        let grantedSnapshot = RuntimePermissionSnapshot(
            inputMonitoringGranted: true,
            accessibilityTrusted: true
        )

        let poll = RuntimePermissionPoll(
            scheduler: scheduler,
            permissionQuery: { _, completion in
                pendingQueries.append(completion)
            },
            logger: { _ in },
            backoffPolicy: .adaptive,
            observeAppActivation: true,
            notificationCenter: center
        )

        let subscription = poll.subscribe { _ in }
        defer { subscription.cancel() }

        // Initial granted transition (change -> stable=0) plus 2 stable polls (stable=2).
        for _ in 0..<3 {
            scheduler.fire()
            let complete = try #require(pendingQueries.popFirst())
            complete(grantedSnapshot)
        }
        #expect(poll.currentPollIntervalMilliseconds == 1_000)

        // Start a 4th query while still at 1s; before it completes, resetBackoff bumps backoffEpoch.
        scheduler.fire()
        #expect(pendingQueries.count == 1)
        poll.resetBackoff(triggerImmediatePoll: false)

        // Completing the stale pre-reset poll must NOT increment post-reset stableGrantedPollCount.
        let staleCompletion = try #require(pendingQueries.popFirst())
        staleCompletion(grantedSnapshot)
        #expect(poll.currentPollIntervalMilliseconds == 1_000)

        // Two post-reset polls must still remain at 1s (stable=1, stable=2).
        for _ in 0..<2 {
            scheduler.fire()
            let complete = try #require(pendingQueries.popFirst())
            complete(grantedSnapshot)
        }
        #expect(poll.currentPollIntervalMilliseconds == 1_000)

        // Third post-reset poll reaches stable=3 -> escalates to 5s.
        scheduler.fire()
        let thirdPostReset = try #require(pendingQueries.popFirst())
        thirdPostReset(grantedSnapshot)
        #expect(poll.currentPollIntervalMilliseconds == 5_000)

        // While a query is in flight, refreshNow() resets to 1s and queues a follow-up poll.
        scheduler.fire()
        #expect(pendingQueries.count == 1)
        poll.refreshNow()
        #expect(poll.currentPollIntervalMilliseconds == 1_000)
        #expect(pendingQueries.count == 1) // No overlapping concurrent query.

        let firstInFlight = try #require(pendingQueries.popFirst())
        firstInFlight(grantedSnapshot)
        #expect(pendingQueries.count == 1) // Queued follow-up poll dispatched immediately.

        // While that follow-up query is in flight, didBecomeActiveNotification queues another poll.
        center.post(name: NSApplication.didBecomeActiveNotification, object: nil)
        #expect(pendingQueries.count == 1)

        let secondInFlight = try #require(pendingQueries.popFirst())
        secondInFlight(grantedSnapshot)
        #expect(pendingQueries.count == 1) // Activation follow-up dispatched immediately.

        let thirdInFlight = try #require(pendingQueries.popFirst())
        thirdInFlight(grantedSnapshot)
        #expect(pendingQueries.count == 0)
    }
}

private final class LockedList<Element>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Element] = []

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return items.count
    }

    func append(_ element: Element) {
        lock.lock()
        items.append(element)
        lock.unlock()
    }

    func popFirst() -> Element? {
        lock.lock()
        defer { lock.unlock() }
        guard !items.isEmpty else { return nil }
        return items.removeFirst()
    }

    func snapshot() -> [Element] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }
}

private final class PollTestState: @unchecked Sendable {
    var granted = false
    var queryCount = 0
}

private final class AdaptivePollTestScheduler: HIDRemoteScheduling, @unchecked Sendable {
    private final class Task: HIDRemoteScheduledTask, @unchecked Sendable {
        let intervalMilliseconds: UInt64
        let action: () -> Void
        private let onCancel: () -> Void
        private(set) var isCancelled = false

        init(intervalMilliseconds: UInt64, action: @escaping () -> Void, onCancel: @escaping () -> Void) {
            self.intervalMilliseconds = intervalMilliseconds
            self.action = action
            self.onCancel = onCancel
        }

        func cancel() {
            guard !isCancelled else { return }
            isCancelled = true
            onCancel()
        }
    }

    private var tasks: [Task] = []
    private(set) var scheduledIntervals: [UInt64] = []
    private(set) var cancelCount = 0

    var activeTaskCount: Int {
        tasks.lazy.filter { !$0.isCancelled }.count
    }

    func schedule(
        afterMilliseconds: UInt64,
        repeatingEveryMilliseconds: UInt64?,
        _ action: @escaping () -> Void
    ) -> HIDRemoteScheduledTask {
        #expect(repeatingEveryMilliseconds == afterMilliseconds)
        scheduledIntervals.append(afterMilliseconds)
        let task = Task(intervalMilliseconds: afterMilliseconds, action: action) { [weak self] in
            self?.cancelCount += 1
        }
        tasks.append(task)
        return task
    }

    func fire() {
        let activeTasks = tasks.filter { !$0.isCancelled }
        activeTasks.forEach { $0.action() }
    }
}

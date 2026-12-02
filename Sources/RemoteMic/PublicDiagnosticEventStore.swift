import Foundation

/// Persists only upload-approved events, independently of encrypted local logs.
/// Safe for concurrent access across logger writes and debounced persistence flushes.
final class PublicDiagnosticEventStore: @unchecked Sendable {
    private struct Record: Codable {
        let occurredAt: Date
        let line: String
    }

    private let fileURL: URL
    private let capacity: Int
    private let ttl: TimeInterval
    private let persistenceDebounceInterval: TimeInterval
    private let now: () -> Date
    private let onPersistenceError: ((Error) -> Void)?
    private let lock = NSLock()
    private let encoder = JSONEncoder()
    private let persistenceQueue: DispatchQueue?
    private var records: [Record]
    private var hasPendingWrite = false
    private var pendingPersistWorkItem: DispatchWorkItem?
    private var pendingPersistToken: UInt64 = 0

    init(
        fileURL: URL,
        capacity: Int = 256,
        ttl: TimeInterval = 7 * 24 * 60 * 60,
        persistenceDebounceInterval: TimeInterval = 0,
        now: @escaping () -> Date = Date.init,
        onPersistenceError: ((Error) -> Void)? = nil
    ) {
        self.fileURL = fileURL
        self.capacity = max(1, capacity)
        self.ttl = ttl
        self.persistenceDebounceInterval = max(0, persistenceDebounceInterval)
        self.now = now
        self.onPersistenceError = onPersistenceError
        self.persistenceQueue = self.persistenceDebounceInterval > 0
            ? DispatchQueue(label: "RemoteMic.publicDiagnosticEventStore.persist", qos: .utility)
            : nil
        let loaded = (try? JSONDecoder().decode([Record].self, from: Data(contentsOf: fileURL))) ?? []
        let cutoff = now().addingTimeInterval(-ttl)
        records = loaded.filter { record in
            record.occurredAt >= cutoff &&
                PublicDiagnosticEvent.parse(record.line)?.isApprovedForUpload == true
        }
        trimLocked()
    }

    deinit {
        pendingPersistToken &+= 1
        pendingPersistWorkItem?.cancel()
        pendingPersistWorkItem = nil
        if hasPendingWrite {
            pruneExpiredLocked()
            try? persistLocked()
        }
    }

    func append(_ event: PublicDiagnosticEvent) throws {
        guard event.isApprovedForUpload, PublicDiagnosticEvent.parse(event.canonicalLine) != nil else { return }
        lock.lock()
        defer { lock.unlock() }
        pruneExpiredLocked()
        records.append(Record(occurredAt: now(), line: event.canonicalLine))
        trimLocked()
        hasPendingWrite = true
        if persistenceDebounceInterval <= 0 || persistenceQueue == nil {
            try persistLocked()
        } else {
            scheduleDebouncedPersistLocked()
        }
    }

    func pending() -> [PublicDiagnosticEvent] {
        lock.lock()
        defer { lock.unlock() }
        pruneExpiredLocked()
        return records.compactMap { PublicDiagnosticEvent.parse($0.line) }
    }

    func acknowledge(_ events: [PublicDiagnosticEvent]) throws {
        lock.lock()
        defer { lock.unlock() }
        for event in events {
            if let index = records.firstIndex(where: { $0.line == event.canonicalLine }) {
                records.remove(at: index)
            }
        }
        pruneExpiredLocked()
        cancelPendingPersistLocked()
        hasPendingWrite = true
        try persistLocked()
    }

    func flush() throws {
        lock.lock()
        defer { lock.unlock() }
        cancelPendingPersistLocked()
        guard hasPendingWrite else { return }
        pruneExpiredLocked()
        try persistLocked()
    }

    func flushNow() throws {
        try flush()
    }

    private func pruneExpiredLocked() {
        let cutoff = now().addingTimeInterval(-ttl)
        records.removeAll { $0.occurredAt < cutoff }
        trimLocked()
    }

    private func trimLocked() {
        if records.count > capacity { records.removeFirst(records.count - capacity) }
    }

    private func cancelPendingPersistLocked() {
        pendingPersistToken &+= 1
        pendingPersistWorkItem?.cancel()
        pendingPersistWorkItem = nil
    }

    private func scheduleDebouncedPersistLocked() {
        cancelPendingPersistLocked()
        let token = pendingPersistToken
        let workItem = DispatchWorkItem { [weak self] in
            self?.flushDebounced(token: token)
        }
        pendingPersistWorkItem = workItem
        persistenceQueue?.asyncAfter(deadline: .now() + persistenceDebounceInterval, execute: workItem)
    }

    private func flushDebounced(token: UInt64) {
        var persistenceError: Error?
        lock.lock()
        guard token == pendingPersistToken else {
            lock.unlock()
            return
        }
        pendingPersistWorkItem = nil
        if hasPendingWrite {
            do {
                pruneExpiredLocked()
                try persistLocked()
            } catch {
                persistenceError = error
            }
        }
        lock.unlock()
        if let persistenceError {
            onPersistenceError?(persistenceError)
        }
    }

    private func persistLocked() throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try encoder.encode(records).write(to: fileURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        hasPendingWrite = false
    }
}

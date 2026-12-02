import AppKit
import Foundation

/// Bounded, thread-safe in-memory cache for read-only bundled/file-backed `NSImage` assets.
///
/// Callers must treat returned `NSImage` instances as immutable (do not mutate `isTemplate`,
/// `size`, `setName(_:)`, or representations).
final class ImageResourceCache: @unchecked Sendable {
    static let defaultCountLimit = 32
    static let defaultTotalCostLimit = 48 * 1024 * 1024 // 48 MiB estimated decoded pixel bytes

    static let shared = ImageResourceCache()

    let countLimit: Int
    let totalCostLimit: Int

    private let lock = NSLock()
    private let cache: NSCache<NSString, NSImage>

    init(
        countLimit: Int = ImageResourceCache.defaultCountLimit,
        totalCostLimit: Int = ImageResourceCache.defaultTotalCostLimit
    ) {
        let resolvedCountLimit = max(1, countLimit)
        let resolvedTotalCostLimit = max(1, totalCostLimit)
        let storage = NSCache<NSString, NSImage>()
        storage.countLimit = resolvedCountLimit
        storage.totalCostLimit = resolvedTotalCostLimit
        self.countLimit = resolvedCountLimit
        self.totalCostLimit = resolvedTotalCostLimit
        cache = storage
    }

    static func image(at url: URL) -> NSImage? {
        shared.image(at: url)
    }

    static func clearCache() {
        shared.removeAll()
    }

    func image(at url: URL) -> NSImage? {
        let key = Self.cacheKey(for: url)
        lock.lock()
        if let cached = cache.object(forKey: key) {
            lock.unlock()
            return cached
        }
        lock.unlock()

        // Decode outside the lock so disk I/O never blocks concurrent cache lookups.
        guard let decoded = NSImage(contentsOf: url) else {
            return nil
        }
        let cost = Self.estimatedMemoryCost(for: decoded)

        lock.lock()
        if let existing = cache.object(forKey: key) {
            lock.unlock()
            return existing
        }
        cache.setObject(decoded, forKey: key, cost: cost)
        lock.unlock()
        return decoded
    }

    func removeAll() {
        lock.lock()
        cache.removeAllObjects()
        lock.unlock()
    }

    static func cacheKey(for url: URL) -> NSString {
        (url.isFileURL ? url.standardizedFileURL.path : url.absoluteString) as NSString
    }

    static func estimatedMemoryCost(for image: NSImage) -> Int {
        var pixelBytes = 0
        for rep in image.representations {
            let width = rep.pixelsWide
            let height = rep.pixelsHigh
            if width > 0 && height > 0 {
                let (pixels, overflow1) = width.multipliedReportingOverflow(by: height)
                let (bytes, overflow2) = pixels.multipliedReportingOverflow(by: 4)
                let repBytes = (overflow1 || overflow2) ? Int.max : bytes
                let (sum, overflow3) = pixelBytes.addingReportingOverflow(repBytes)
                pixelBytes = overflow3 ? Int.max : sum
            }
        }
        if pixelBytes > 0 {
            return pixelBytes
        }
        return estimatedMemoryCost(forSize: image.size)
    }

    static func estimatedMemoryCost(forSize size: NSSize) -> Int {
        let width = clampedPositiveDimension(size.width)
        let height = clampedPositiveDimension(size.height)
        let (pixels, overflow1) = width.multipliedReportingOverflow(by: height)
        let (bytes, overflow2) = pixels.multipliedReportingOverflow(by: 4)
        return (overflow1 || overflow2) ? Int.max : max(1, bytes)
    }

    static func clampedPositiveDimension(_ dimension: CGFloat) -> Int {
        let value = Double(dimension)
        guard value.isFinite, value > 1 else {
            return 1
        }
        let rounded = value.rounded(.up)
        guard rounded.isFinite else {
            return Int.max
        }
        if rounded >= Double(Int.max) {
            return Int.max
        }
        return max(1, Int(rounded))
    }
}

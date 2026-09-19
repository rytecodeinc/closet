//
//  ProfileAvatarImageCache.swift
//  closet
//
//  Two-tier cache for remote (other-user) profile avatars — memory + disk —
//  matching image-heavy social apps: show last-known while refreshing, LRU eviction.
//

import CryptoKit
import Foundation
import UIKit

/// Memory (fast) + disk (survives relaunch) cache for HTTPS profile avatars.
/// Keys are avatar URL strings (including `?v=`). Also tracks last URL per `userId`
/// so a new version can load while the previous face stays on screen.
enum ProfileAvatarImageCache {
    private static let memory = NSCache<NSString, UIImage>()
    private static let ioQueue = DispatchQueue(label: "closet.ProfileAvatarImageCache.io", qos: .utility)
    private static let indexLock = NSLock()
    private static var index: DiskIndex = loadIndexFromDisk()
    private static var didConfigureMemory = false

    /// ~150 recent faces in RAM.
    private static let memoryCountLimit = 150
    /// ~32 MB memory budget (cost ≈ decoded pixel bytes / 4 compressed estimate).
    private static let memoryTotalCostLimit = 32 * 1024 * 1024
    /// ~96 MB on-disk budget for remote avatars.
    private static let diskByteLimit = 96 * 1024 * 1024

    private static var directoryURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("RemoteProfileAvatars", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    private static var indexURL: URL {
        directoryURL.appendingPathComponent("index.json", isDirectory: false)
    }

    private static func configureMemoryIfNeeded() {
        guard !didConfigureMemory else { return }
        didConfigureMemory = true
        memory.countLimit = memoryCountLimit
        memory.totalCostLimit = memoryTotalCostLimit
    }

    // MARK: - Public API

    /// Memory first, then disk (sync). Prefer for URL-keyed lookups.
    static func image(for urlKey: String) -> UIImage? {
        configureMemoryIfNeeded()
        let key = urlKey as NSString
        if let mem = memory.object(forKey: key) {
            touchAccess(urlKey: urlKey)
            return mem
        }
        guard let image = readDiskImageSync(urlKey: urlKey) else { return nil }
        storeInMemory(image, for: urlKey)
        touchAccess(urlKey: urlKey)
        return image
    }

    /// Last-known face for a user (any prior URL). Used while a newer URL loads.
    static func image(forUserId userId: UUID) -> UIImage? {
        configureMemoryIfNeeded()
        let userKey = userId.uuidString
        indexLock.lock()
        let lastURL = index.userIdToURL[userKey]
        indexLock.unlock()
        guard let lastURL, !lastURL.isEmpty else { return nil }
        return image(for: lastURL)
    }

    static func store(_ image: UIImage, for urlKey: String) {
        store(image, jpegData: image.jpegData(compressionQuality: 0.82), for: urlKey, userId: nil, etag: nil)
    }

    static func store(
        _ image: UIImage,
        jpegData: Data?,
        for urlKey: String,
        userId: UUID?,
        etag: String?
    ) {
        configureMemoryIfNeeded()
        storeInMemory(image, for: urlKey)
        let data = jpegData ?? image.jpegData(compressionQuality: 0.82)
        guard let data, !data.isEmpty else { return }
        ioQueue.async {
            writeDiskEntry(data: data, urlKey: urlKey, userId: userId, etag: etag)
        }
    }

    static func remove(for urlKey: String) {
        configureMemoryIfNeeded()
        memory.removeObject(forKey: urlKey as NSString)
        ioQueue.async {
            removeDiskEntry(urlKey: urlKey)
        }
    }

    /// Clears memory + disk (e.g. sign-out).
    static func clearAll() {
        configureMemoryIfNeeded()
        memory.removeAllObjects()
        ioQueue.async {
            indexLock.lock()
            index = DiskIndex()
            indexLock.unlock()
            let dir = directoryURL
            if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
                for file in files {
                    try? FileManager.default.removeItem(at: file)
                }
            }
            persistIndexUnlocked(DiskIndex())
        }
    }

    /// Warm memory/disk for visible lists (Friends, Notifications). Network only on miss.
    static func prefetch(profiles: [PublicUserProfile]) {
        let targets: [(url: URL, userId: UUID)] = profiles.compactMap { profile in
            guard let raw = profile.avatarUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty,
                  let url = URL(string: raw),
                  !url.isFileURL else { return nil }
            return (url, profile.userId)
        }
        guard !targets.isEmpty else { return }
        Task.detached(priority: .utility) {
            await withTaskGroup(of: Void.self) { group in
                for target in targets.prefix(40) {
                    group.addTask {
                        await prefetchOne(url: target.url, userId: target.userId)
                    }
                }
            }
        }
    }

    // MARK: - Prefetch / network

    private static func prefetchOne(url: URL, userId: UUID) async {
        let urlKey = url.absoluteString
        if image(for: urlKey) != nil { return }
        do {
            var request = URLRequest(url: url)
            request.cachePolicy = .returnCacheDataElseLoad
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let image = UIImage(data: data) else { return }
            let etag = http.value(forHTTPHeaderField: "ETag")
            store(image, jpegData: data, for: urlKey, userId: userId, etag: etag)
        } catch {
            // Prefetch failures are silent.
        }
    }

    // MARK: - Memory

    private static func storeInMemory(_ image: UIImage, for urlKey: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memory.setObject(image, forKey: urlKey as NSString, cost: max(cost, 1))
    }

    // MARK: - Disk I/O

    private static func fileURL(forUrlKey urlKey: String) -> URL {
        let digest = SHA256.hash(data: Data(urlKey.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return directoryURL.appendingPathComponent("\(hex).jpg", isDirectory: false)
    }

    private static func readDiskImageSync(urlKey: String) -> UIImage? {
        let file = fileURL(forUrlKey: urlKey)
        guard FileManager.default.fileExists(atPath: file.path),
              let data = try? Data(contentsOf: file),
              let image = UIImage(data: data) else { return nil }
        return image
    }

    private static func touchAccess(urlKey: String) {
        ioQueue.async {
            indexLock.lock()
            defer { indexLock.unlock() }
            guard var entry = index.entries[urlKey] else { return }
            entry.lastAccess = Date().timeIntervalSince1970
            index.entries[urlKey] = entry
            persistIndexUnlocked(index)
        }
    }

    private static func writeDiskEntry(data: Data, urlKey: String, userId: UUID?, etag: String?) {
        let file = fileURL(forUrlKey: urlKey)
        do {
            try data.write(to: file, options: .atomic)
        } catch {
            return
        }
        indexLock.lock()
        let now = Date().timeIntervalSince1970
        index.entries[urlKey] = DiskEntry(
            fileName: file.lastPathComponent,
            byteSize: data.count,
            lastAccess: now,
            etag: etag
        )
        if let userId {
            index.userIdToURL[userId.uuidString] = urlKey
        }
        evictIfNeededUnlocked()
        let snapshot = index
        indexLock.unlock()
        persistIndexUnlocked(snapshot)
    }

    private static func removeDiskEntry(urlKey: String) {
        let file = fileURL(forUrlKey: urlKey)
        try? FileManager.default.removeItem(at: file)
        indexLock.lock()
        index.entries.removeValue(forKey: urlKey)
        let staleUsers = index.userIdToURL.filter { $0.value == urlKey }.map(\.key)
        for user in staleUsers {
            index.userIdToURL.removeValue(forKey: user)
        }
        let snapshot = index
        indexLock.unlock()
        persistIndexUnlocked(snapshot)
    }

    private static func evictIfNeededUnlocked() {
        var total = index.entries.values.reduce(0) { $0 + $1.byteSize }
        guard total > diskByteLimit else { return }
        let ordered = index.entries.sorted { $0.value.lastAccess < $1.value.lastAccess }
        for (urlKey, entry) in ordered {
            guard total > diskByteLimit else { break }
            let file = directoryURL.appendingPathComponent(entry.fileName)
            try? FileManager.default.removeItem(at: file)
            index.entries.removeValue(forKey: urlKey)
            total -= entry.byteSize
            let staleUsers = index.userIdToURL.filter { $0.value == urlKey }.map(\.key)
            for user in staleUsers {
                index.userIdToURL.removeValue(forKey: user)
            }
        }
    }

    private static func loadIndexFromDisk() -> DiskIndex {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode(DiskIndex.self, from: data) else {
            return DiskIndex()
        }
        return decoded
    }

    private static func persistIndexUnlocked(_ snapshot: DiskIndex) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}

// MARK: - Index models

private struct DiskEntry: Codable {
    var fileName: String
    var byteSize: Int
    var lastAccess: TimeInterval
    var etag: String?
}

private struct DiskIndex: Codable {
    var entries: [String: DiskEntry] = [:]
    var userIdToURL: [String: String] = [:]
}

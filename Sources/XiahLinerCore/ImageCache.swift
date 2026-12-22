import AppKit
import CryptoKit

/// Downloads remote images once and keeps them on disk, so that outlines keep rendering
/// images (including `img.supurazako.com` WebP files) even when offline.
public final class ImageCache: @unchecked Sendable {

    public static let shared = ImageCache()

    private let memory = NSCache<NSString, NSImage>()
    private let cacheDirectory: URL
    private let session: URLSession
    private let lock = NSLock()
    private var inFlight: [String: [(NSImage?) -> Void]] = [:]

    public init(cacheDirectory: URL? = nil) {
        let base = cacheDirectory ?? FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.supurazako.xiahliner", isDirectory: true)
            .appendingPathComponent("images", isDirectory: true)
        self.cacheDirectory = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)

        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 60
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.urlCache = URLCache(memoryCapacity: 32 * 1024 * 1024, diskCapacity: 256 * 1024 * 1024)
        self.session = URLSession(configuration: configuration)

        memory.countLimit = 200
    }

    /// Returns a cached image synchronously (memory, then disk) without touching the network.
    public func cachedImage(for url: URL) -> NSImage? {
        let key = url.absoluteString as NSString
        if let image = memory.object(forKey: key) { return image }
        let file = diskURL(for: url)
        guard let image = NSImage(contentsOf: file) else { return nil }
        memory.setObject(image, forKey: key)
        return image
    }

    /// Loads an image from memory/disk cache, or downloads it. Completion is always called on the main thread.
    public func loadImage(for url: URL, completion: @escaping (NSImage?) -> Void) {
        if let image = cachedImage(for: url) {
            completion(image)
            return
        }

        let key = url.absoluteString
        lock.lock()
        if inFlight[key] != nil {
            inFlight[key]?.append(completion)
            lock.unlock()
            return
        }
        inFlight[key] = [completion]
        lock.unlock()

        let task = session.dataTask(with: url) { [weak self] data, response, _ in
            guard let self else { return }
            var image: NSImage?
            if let data, let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                let mime = http.mimeType?.lowercased() ?? ""
                if mime.isEmpty || mime.hasPrefix("image/") || mime == "application/octet-stream" {
                    image = NSImage(data: data)
                    if image != nil {
                        try? FileManager.default.createDirectory(at: self.cacheDirectory, withIntermediateDirectories: true)
                        try? data.write(to: self.diskURL(for: url), options: .atomic)
                    }
                }
            }
            DispatchQueue.main.async {
                self.lock.lock()
                let callbacks = self.inFlight.removeValue(forKey: key) ?? []
                self.lock.unlock()
                if let image {
                    self.memory.setObject(image, forKey: key as NSString)
                }
                for callback in callbacks { callback(image) }
            }
        }
        task.resume()
    }

    /// Disk location of the cached copy for a URL (exposed for tests and cache maintenance).
    public func diskURL(for url: URL) -> URL {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        let ext = url.pathExtension.lowercased()
        let suffix = ext.isEmpty ? "img" : ext
        return cacheDirectory.appendingPathComponent("\(hex).\(suffix)")
    }

    /// Total size of the on-disk cache in bytes.
    public func diskUsage() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: cacheDirectory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    /// Removes cached files older than `maxAge` seconds. Called at launch.
    public func pruneOlderThan(_ maxAge: TimeInterval) {
        let cutoff = Date().addingTimeInterval(-maxAge)
        guard let files = try? FileManager.default.contentsOfDirectory(at: cacheDirectory, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for file in files {
            if let date = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, date < cutoff {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}

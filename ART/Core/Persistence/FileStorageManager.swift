import Foundation
import ImageIO

struct StorageBreakdown: Sendable {
    var libraryAudioBytes: Int64 = 0
    var downloadsBytes: Int64 = 0
    var artworkBytes: Int64 = 0
    var playlistCoversBytes: Int64 = 0
    var tempCacheBytes: Int64 = 0

    var totalBytes: Int64 {
        libraryAudioBytes + downloadsBytes + artworkBytes + playlistCoversBytes + tempCacheBytes
    }
}

final class FileStorageManager: @unchecked Sendable {
    static let shared = FileStorageManager()

    enum Subdirectory: String {
        case libraryAudio = "LibraryAudio"
        case downloads = "Downloads"
        case artwork = "Artwork"
        case playlistCovers = "PlaylistCovers"
        case exports = "Exports"
    }

    private let fileManager: FileManager
    private let documentsURLOverride: URL?

    init(fileManager: FileManager = .default, documentsURLOverride: URL? = nil) {
        self.fileManager = fileManager
        self.documentsURLOverride = documentsURLOverride
        ensureDirectoriesExist()
    }

    var documentsDirectory: URL {
        if let documentsURLOverride {
            return documentsURLOverride
        }
        return fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    var temporaryDirectory: URL {
        fileManager.temporaryDirectory
    }

    func directoryURL(for subdirectory: Subdirectory) -> URL {
        documentsDirectory.appendingPathComponent(subdirectory.rawValue, isDirectory: true)
    }

    func ensureDirectoriesExist() {
        for sub in [
            Subdirectory.libraryAudio,
            .downloads,
            .artwork,
            .playlistCovers,
            .exports
        ] {
            let url = directoryURL(for: sub)
            if !fileManager.fileExists(atPath: url.path) {
                try? fileManager.createDirectory(at: url, withIntermediateDirectories: true)
            }
        }
    }

    func resolveDocumentsURL(relativePath: String) -> URL? {
        guard !relativePath.isEmpty else { return nil }
        return documentsDirectory.appendingPathComponent(relativePath)
    }

    /// Copies a security-scoped or external audio file into `Documents/LibraryAudio/` and returns its relative path and byte size.
    func copyImportedAudioFile(from sourceURL: URL) throws -> (relativePath: String, fileSize: Int64, fileExtension: String) {
        ensureDirectoriesExist()
        let ext = sourceURL.pathExtension.isEmpty ? "mp3" : sourceURL.pathExtension.lowercased()
        let sanitizedBase = sourceURL.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        let uniqueName = "\(sanitizedBase)_\(UUID().uuidString.prefix(8)).\(ext)"
        let relativePath = "\(Subdirectory.libraryAudio.rawValue)/\(uniqueName)"
        let destinationURL = documentsDirectory.appendingPathComponent(relativePath)

        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.copyItem(at: sourceURL, to: destinationURL)

        let attrs = try fileManager.attributesOfItem(atPath: destinationURL.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        return (relativePath, size, ext)
    }

    func moveDownloadedFile(from tempURL: URL, suggestedTitle: String, fileExtension: String) throws -> (relativePath: String, fileSize: Int64) {
        ensureDirectoriesExist()
        let ext = fileExtension.isEmpty ? "mp3" : fileExtension.lowercased()
        let sanitizedBase = suggestedTitle
            .replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
        let uniqueName = "\(sanitizedBase)_\(UUID().uuidString.prefix(8)).\(ext)"
        let relativePath = "\(Subdirectory.downloads.rawValue)/\(uniqueName)"
        let destinationURL = documentsDirectory.appendingPathComponent(relativePath)

        if fileManager.fileExists(atPath: destinationURL.path) {
            try fileManager.removeItem(at: destinationURL)
        }
        try fileManager.moveItem(at: tempURL, to: destinationURL)

        let attrs = try fileManager.attributesOfItem(atPath: destinationURL.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        return (relativePath, size)
    }

    func saveArtworkData(_ data: Data, fileNamePrefix: String = "art") throws -> String {
        ensureDirectoriesExist()
        let fileName = "\(fileNamePrefix)_\(UUID().uuidString.prefix(8)).jpg"
        let relativePath = "\(Subdirectory.artwork.rawValue)/\(fileName)"
        let url = documentsDirectory.appendingPathComponent(relativePath)
        let optimized = Self.optimizedArtworkJPEG(from: data, maxPixelSize: 640, quality: 0.78)
        try (optimized ?? data).write(to: url, options: .atomic)
        return relativePath
    }

    /// Re-encodes older, oversized embedded covers in place. It only replaces a file
    /// when the optimized JPEG is smaller, so an unsuccessful conversion is harmless.
    @discardableResult
    func optimizeExistingArtwork(maxPixelSize: Int = 640, minimumFileSize: Int = 180_000, maxFiles: Int = 80) -> Int {
        let artworkDirectory = directoryURL(for: .artwork)
        guard let files = fileManager.enumerator(
            at: artworkDirectory,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return 0 }

        var optimizedCount = 0
        for case let url as URL in files {
            if optimizedCount >= maxFiles { break }
            guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  (values.fileSize ?? 0) >= minimumFileSize,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let thumbnail = Self.makeArtworkThumbnail(from: source, maxPixelSize: maxPixelSize)
            else { continue }

            let output = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil) else {
                continue
            }
            CGImageDestinationAddImage(
                destination,
                thumbnail,
                [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary
            )
            guard CGImageDestinationFinalize(destination),
                  output.length > 0,
                  output.length < (values.fileSize ?? Int.max),
                  (try? (output as Data).write(to: url, options: .atomic)) != nil
            else { continue }
            optimizedCount += 1
        }
        return optimizedCount
    }

    private static func optimizedArtworkJPEG(from data: Data, maxPixelSize: Int, quality: Double) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let thumbnail = makeArtworkThumbnail(from: source, maxPixelSize: maxPixelSize)
        else { return nil }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, "public.jpeg" as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(
            destination,
            thumbnail,
            [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination), output.length > 0 else { return nil }
        return output as Data
    }

    private static func makeArtworkThumbnail(from source: CGImageSource, maxPixelSize: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    func savePlaylistCoverPNG(_ data: Data, playlistID: UUID) throws -> String {
        ensureDirectoriesExist()
        let fileName = "cover_\(playlistID.uuidString).png"
        let relativePath = "\(Subdirectory.playlistCovers.rawValue)/\(fileName)"
        let url = documentsDirectory.appendingPathComponent(relativePath)
        try data.write(to: url, options: .atomic)
        return relativePath
    }

    func deleteFile(atRelativePath relativePath: String?) {
        guard let relativePath, let url = resolveDocumentsURL(relativePath: relativePath) else { return }
        if fileManager.fileExists(atPath: url.path) {
            try? fileManager.removeItem(at: url)
        }
    }

    func clearTemporaryCache() {
        let tmp = temporaryDirectory
        guard let contents = try? fileManager.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) else { return }
        for item in contents {
            try? fileManager.removeItem(at: item)
        }
    }

    func calculateStorageBreakdown() -> StorageBreakdown {
        StorageBreakdown(
            libraryAudioBytes: directorySize(directoryURL(for: .libraryAudio)),
            downloadsBytes: directorySize(directoryURL(for: .downloads)),
            artworkBytes: directorySize(directoryURL(for: .artwork)),
            playlistCoversBytes: directorySize(directoryURL(for: .playlistCovers)),
            tempCacheBytes: directorySize(temporaryDirectory)
        )
    }

    func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = fileManager.enumerator(
            at: url,
            includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let values = try? fileURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
               values.isRegularFile == true,
               let size = values.fileSize {
                total += Int64(size)
            }
        }
        return total
    }

    static func formatByteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}


/// Keeps user-selected Files folders reachable through security-scoped bookmarks.
/// Audio files remain in their original folder; only metadata and artwork are stored by A.R.T.
final class ExternalMusicFolderAccess {
    static let shared = ExternalMusicFolderAccess()

    private let defaults = UserDefaults.standard
    private let registryKey = "art.externalMusicFolders.registry.v1"
    private let bookmarkKeyPrefix = "art.externalMusicFolders.bookmark."
    private var activeFolders: [UUID: (url: URL, didStartAccessing: Bool)] = [:]

    private init() {}

    func registerFolder(at selectedURL: URL) throws -> UUID {
        let folderURL = selectedURL.standardizedFileURL
        guard folderURL.startAccessingSecurityScopedResource() else {
            throw NSError(
                domain: "ARTFolderAccess",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "iOS did not grant access to the selected folder."]
            )
        }

        do {
            let bookmark = try folderURL.bookmarkData(
                options: .minimalBookmark,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            var registry = defaults.dictionary(forKey: registryKey) as? [String: String] ?? [:]
            let folderID = registry[folderURL.path].flatMap { UUID(uuidString: $0) } ?? UUID()

            defaults.set(bookmark, forKey: bookmarkKeyPrefix + folderID.uuidString)
            registry[folderURL.path] = folderID.uuidString
            defaults.set(registry, forKey: registryKey)

            if let previous = activeFolders.removeValue(forKey: folderID),
               previous.didStartAccessing {
                previous.url.stopAccessingSecurityScopedResource()
            }
            activeFolders[folderID] = (folderURL, true)
            return folderID
        } catch {
            folderURL.stopAccessingSecurityScopedResource()
            throw error
        }
    }

    func rootURL(for folderID: UUID) -> URL? {
        if let active = activeFolders[folderID] {
            return active.url
        }
        guard let bookmark = defaults.data(forKey: bookmarkKeyPrefix + folderID.uuidString) else {
            return nil
        }

        do {
            var isStale = false
            let folderURL = try URL(
                resolvingBookmarkData: bookmark,
                options: [],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            guard folderURL.startAccessingSecurityScopedResource() else {
                return nil
            }
            if isStale,
               let refreshed = try? folderURL.bookmarkData(
                   options: .minimalBookmark,
                   includingResourceValuesForKeys: nil,
                   relativeTo: nil
               ) {
                defaults.set(refreshed, forKey: bookmarkKeyPrefix + folderID.uuidString)
            }
            activeFolders[folderID] = (folderURL, true)
            return folderURL
        } catch {
            return nil
        }
    }

    func fileURL(folderID: UUID, relativePath: String) -> URL? {
        let normalized = relativePath.replacingOccurrences(of: "\\", with: "/")
        guard !normalized.isEmpty,
              !normalized.hasPrefix("/"),
              !normalized.split(separator: "/").contains(".."),
              let root = rootURL(for: folderID)
        else { return nil }

        let rootPath = root.standardizedFileURL.path
        let candidate = root.appendingPathComponent(normalized).standardizedFileURL
        guard candidate.path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/") else {
            return nil
        }
        return candidate
    }

    deinit {
        for folder in activeFolders.values where folder.didStartAccessing {
            folder.url.stopAccessingSecurityScopedResource()
        }
    }
}

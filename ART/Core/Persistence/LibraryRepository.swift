import Foundation
import SwiftData

private struct FolderAudioCandidate: Sendable {
    let url: URL
    let relativePath: String
    let fileFormat: String
    let fileSize: Int64
}

@MainActor
final class LibraryRepository {
    let modelContext: ModelContext
    private let storage: FileStorageManager

    init(modelContext: ModelContext, storage: FileStorageManager = .shared) {
        self.modelContext = modelContext
        self.storage = storage
    }

    // MARK: - Tracks

    func fetchAllTracks() -> [TrackEntity] {
        let descriptor = FetchDescriptor<TrackEntity>(
            sortBy: [SortDescriptor(\.dateAdded, order: .reverse)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    func fetchTrack(id: UUID) -> TrackEntity? {
        let descriptor = FetchDescriptor<TrackEntity>(
            predicate: #Predicate { $0.id == id }
        )
        return try? modelContext.fetch(descriptor).first
    }

    /// Indexes audio files in a user-selected folder without copying the audio into A.R.T.
    /// A bookmark is stored so the folder can be resolved again after relaunch.
    func importAudioFolder(at selectedFolderURL: URL) async throws -> [TrackEntity] {
        let folderAccess = ExternalMusicFolderAccess.shared
        let folderID = try folderAccess.registerFolder(at: selectedFolderURL)
        guard let folderURL = folderAccess.rootURL(for: folderID) else {
            throw NSError(
                domain: "ARTLibraryImport",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "A.R.T. could not reopen the selected folder. Please select it again."]
            )
        }

        let supportedExtensions: Set<String> = [
            "mp3", "m4a", "wav", "aiff", "aif", "aac", "caf", "flac"
        ]

        // File Provider enumeration can block while it queries iCloud or another
        // provider. Keep that work off the main actor so Library remains responsive.
        var candidates = try await Task.detached(priority: .utility) { () throws -> [FolderAudioCandidate] in
            let resourceKeys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
            var candidates: [FolderAudioCandidate] = []
            var enumerationFailed = false
            var coordinationError: NSError?

            let coordinator = NSFileCoordinator(filePresenter: nil)
            coordinator.coordinate(
                readingItemAt: folderURL,
                options: [.withoutChanges],
                error: &coordinationError
            ) { coordinatedFolderURL in
                guard let enumerator = FileManager.default.enumerator(
                    at: coordinatedFolderURL,
                    includingPropertiesForKeys: Array(resourceKeys),
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) else {
                    enumerationFailed = true
                    return
                }

                let rootPath = coordinatedFolderURL.standardizedFileURL.path
                let rootPrefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
                for case let fileURL as URL in enumerator {
                    let fileFormat = fileURL.pathExtension.lowercased()
                    guard supportedExtensions.contains(fileFormat),
                          let values = try? fileURL.resourceValues(forKeys: resourceKeys),
                          values.isRegularFile == true
                    else { continue }

                    let standardizedPath = fileURL.standardizedFileURL.path
                    guard standardizedPath.hasPrefix(rootPrefix) else { continue }
                    let relativePath = String(standardizedPath.dropFirst(rootPrefix.count))
                    guard !relativePath.isEmpty else { continue }

                    candidates.append(FolderAudioCandidate(
                        url: fileURL,
                        relativePath: relativePath,
                        fileFormat: fileFormat,
                        fileSize: Int64(values.fileSize ?? 0)
                    ))
                }
            }

            if let coordinationError {
                throw coordinationError
            }
            if enumerationFailed {
                throw NSError(
                    domain: "ARTLibraryImport",
                    code: 3,
                    userInfo: [NSLocalizedDescriptionKey: "A.R.T. could not scan the selected folder."]
                )
            }
            return candidates
        }.value

        guard !candidates.isEmpty else {
            throw NSError(
                domain: "ARTLibraryImport",
                code: 4,
                userInfo: [NSLocalizedDescriptionKey: "No supported audio files were found in that folder."]
            )
        }

        let existingPaths = Set(
            fetchAllTracks()
                .filter { $0.sourceKind == .externalFile && $0.externalFolderID == folderID }
                .map(\.fileRelativePath)
        )
        candidates.removeAll { existingPaths.contains($0.relativePath) }
        guard !candidates.isEmpty else { return [] }

        var imported: [TrackEntity] = []
        let batchSize = 4
        for batchStart in stride(from: 0, to: candidates.count, by: batchSize) {
            let batchEnd = min(batchStart + batchSize, candidates.count)
            let indices = Array(batchStart..<batchEnd)
            let storage = self.storage
            let metadataResults = await withTaskGroup(of: (Int, AudioMetadata, String?).self) { group in
                for index in indices {
                    let candidate = candidates[index]
                    group.addTask(priority: .utility) {
                        let metadata = await AudioMetadataExtractor.extract(
                            from: candidate.url,
                            fallbackTitle: candidate.url.deletingPathExtension().lastPathComponent
                        )
                        let artworkPath: String?
                        if let artworkData = metadata.artworkData {
                            artworkPath = try? storage.saveArtworkData(
                                artworkData,
                                fileNamePrefix: "folder"
                            )
                        } else {
                            artworkPath = nil
                        }
                        return (index, metadata, artworkPath)
                    }
                }

                var results: [(Int, AudioMetadata, String?)] = []
                for await result in group {
                    results.append(result)
                }
                return results.sorted { $0.0 < $1.0 }
            }

            for (index, metadata, artworkRelativePath) in metadataResults {
                let candidate = candidates[index]
                let track = TrackEntity(
                    title: metadata.title,
                    artist: metadata.artist,
                    album: metadata.album,
                    genre: metadata.genre,
                    duration: metadata.duration,
                    fileRelativePath: candidate.relativePath,
                    externalFolderID: folderID,
                    artworkRelativePath: artworkRelativePath,
                    sourceKind: .externalFile,
                    fileFormat: candidate.fileFormat,
                    fileSizeBytes: candidate.fileSize
                )
                modelContext.insert(track)
                imported.append(track)
            }
        }

        try modelContext.save()
        return imported
    }

    func importAudioFiles(urls: [URL]) async throws -> [TrackEntity] {
        var imported: [TrackEntity] = []
        for url in urls {
            let needsStop = url.startAccessingSecurityScopedResource()
            defer {
                if needsStop {
                    url.stopAccessingSecurityScopedResource()
                }
            }

            let copied = try storage.copyImportedAudioFile(from: url)
            let resolvedURL = storage.resolveDocumentsURL(relativePath: copied.relativePath)
            let metadata = await AudioMetadataExtractor.extract(
                from: resolvedURL ?? url,
                fallbackTitle: url.deletingPathExtension().lastPathComponent
            )

            var artworkRelativePath: String?
            if let artworkData = metadata.artworkData {
                artworkRelativePath = try? storage.saveArtworkData(artworkData, fileNamePrefix: "track")
            }

            let track = TrackEntity(
                title: metadata.title,
                artist: metadata.artist,
                album: metadata.album,
                genre: metadata.genre,
                duration: metadata.duration,
                fileRelativePath: copied.relativePath,
                artworkRelativePath: artworkRelativePath,
                sourceKind: .importedFile,
                fileFormat: copied.fileExtension,
                fileSizeBytes: copied.fileSize
            )
            modelContext.insert(track)
            imported.append(track)
        }
        try modelContext.save()
        return imported
    }

    func registerDownloadedTrack(
        title: String,
        artist: String,
        album: String,
        fileRelativePath: String,
        fileFormat: String,
        fileSizeBytes: Int64
    ) async -> TrackEntity {
        let resolvedURL = storage.resolveDocumentsURL(relativePath: fileRelativePath)
        let metadata = resolvedURL != nil
            ? await AudioMetadataExtractor.extract(from: resolvedURL!, fallbackTitle: title)
            : AudioMetadata(title: title, artist: artist, album: album, genre: "Downloads", duration: 0, artworkData: nil)

        var artworkRelativePath: String?
        if let artworkData = metadata.artworkData {
            artworkRelativePath = try? storage.saveArtworkData(artworkData, fileNamePrefix: "dl")
        }

        let track = TrackEntity(
            title: metadata.title.isEmpty ? title : metadata.title,
            artist: metadata.artist == "Unknown Artist" ? artist : metadata.artist,
            album: metadata.album == "Unknown Album" ? album : metadata.album,
            genre: metadata.genre,
            duration: metadata.duration,
            fileRelativePath: fileRelativePath,
            artworkRelativePath: artworkRelativePath,
            sourceKind: .downloadedAudio,
            fileFormat: fileFormat,
            fileSizeBytes: fileSizeBytes
        )
        modelContext.insert(track)
        try? modelContext.save()
        return track
    }

    func toggleFavorite(track: TrackEntity) {
        track.isFavorite.toggle()
        try? modelContext.save()
    }

    func deleteTrack(_ track: TrackEntity) {
        // Tracks in user-selected folders are references, not app-owned files.
        if track.sourceKind != .externalFile {
            storage.deleteFile(atRelativePath: track.fileRelativePath)
        }
        storage.deleteFile(atRelativePath: track.artworkRelativePath)
        modelContext.delete(track)
        try? modelContext.save()
    }

    // MARK: - Playlists

    func fetchAllPlaylists() -> [PlaylistEntity] {
        let descriptor = FetchDescriptor<PlaylistEntity>(
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        return (try? modelContext.fetch(descriptor)) ?? []
    }

    @discardableResult
    func createPlaylist(name: String, summary: String = "", cassetteTemplate: CassetteTemplate = .creamClassic) -> PlaylistEntity {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let playlist = PlaylistEntity(
            name: trimmed.isEmpty ? "Untitled Tape" : trimmed,
            summary: summary,
            cassetteTemplateRaw: cassetteTemplate.rawValue
        )
        modelContext.insert(playlist)
        try? modelContext.save()
        return playlist
    }

    func renamePlaylist(_ playlist: PlaylistEntity, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        playlist.name = trimmed
        playlist.updatedAt = Date()
        try? modelContext.save()
    }

    func deletePlaylist(_ playlist: PlaylistEntity) {
        storage.deleteFile(atRelativePath: playlist.coverImageRelativePath)
        modelContext.delete(playlist)
        try? modelContext.save()
    }

    func addTracks(_ tracks: [TrackEntity], to playlist: PlaylistEntity) {
        var nextIndex = (playlist.orderedEntries.last?.sortIndex ?? -1) + 1
        for track in tracks {
            let entry = PlaylistEntryEntity(
                sortIndex: nextIndex,
                playlist: playlist,
                track: track
            )
            modelContext.insert(entry)
            playlist.entries.append(entry)
            nextIndex += 1
        }
        playlist.updatedAt = Date()
        try? modelContext.save()
    }

    func removeEntries(at offsets: IndexSet, from playlist: PlaylistEntity) {
        let ordered = playlist.orderedEntries
        for index in offsets where ordered.indices.contains(index) {
            let entry = ordered[index]
            modelContext.delete(entry)
        }
        reindexPlaylist(playlist)
        playlist.updatedAt = Date()
        try? modelContext.save()
    }

    func moveEntries(from source: IndexSet, to destination: Int, in playlist: PlaylistEntity) {
        var ordered = playlist.orderedEntries
        ordered.move(fromOffsets: source, toOffset: destination)
        for (idx, entry) in ordered.enumerated() {
            entry.sortIndex = idx
        }
        playlist.updatedAt = Date()
        try? modelContext.save()
    }

    func reindexPlaylist(_ playlist: PlaylistEntity) {
        let remaining = playlist.entries
            .filter { !$0.isDeleted }
            .sorted { $0.sortIndex < $1.sortIndex }
        for (idx, entry) in remaining.enumerated() {
            entry.sortIndex = idx
        }
    }

    func saveCoverDesign(
        for playlist: PlaylistEntity,
        design: PlaylistCoverDesign,
        pngData: Data?
    ) {
        playlist.cassetteTemplate = design.cassetteTemplate
        playlist.coverDesignJSON = try? JSONEncoder().encode(design)
        if let pngData,
           let relativePath = try? storage.savePlaylistCoverPNG(pngData, playlistID: playlist.id) {
            playlist.coverImageRelativePath = relativePath
        }
        playlist.updatedAt = Date()
        try? modelContext.save()
    }

    // MARK: - Portable Export

    func exportPortableArchive() throws -> URL {
        let tracks = fetchAllTracks().map {
            PortableTrack(
                id: $0.id,
                title: $0.title,
                artist: $0.artist,
                album: $0.album,
                genre: $0.genre,
                duration: $0.duration,
                fileRelativePath: $0.fileRelativePath,
                sourceKind: $0.sourceKindRaw,
                fileFormat: $0.fileFormat,
                fileSizeBytes: $0.fileSizeBytes,
                isFavorite: $0.isFavorite,
                playCount: $0.playCount,
                dateAdded: $0.dateAdded
            )
        }
        let playlists = fetchAllPlaylists().map { playlist in
            let design = playlist.coverDesignJSON.flatMap {
                try? JSONDecoder().decode(PlaylistCoverDesign.self, from: $0)
            }
            return PortablePlaylist(
                id: playlist.id,
                name: playlist.name,
                summary: playlist.summary,
                createdAt: playlist.createdAt,
                cassetteTemplate: playlist.cassetteTemplateRaw,
                trackIDs: playlist.orderedTracks.map(\.id),
                coverDesign: design
            )
        }
        let stationDesc = FetchDescriptor<RadioStationEntity>()
        let stations = ((try? modelContext.fetch(stationDesc)) ?? []).map {
            PortableRadioStation(
                id: $0.id,
                name: $0.name,
                tagline: $0.tagline,
                streamURL: $0.streamURLString,
                genre: $0.genreRaw,
                mood: $0.moodRaw,
                accentHex: $0.accentHex,
                isFavorite: $0.isFavorite,
                isCustom: $0.isCustom
            )
        }

        let archive = PortableLibraryArchive(
            tracks: tracks,
            playlists: playlists,
            radioStations: stations
        )
        let data = try PortableLibraryCodec.encode(archive)
        let exportURL = storage.directoryURL(for: .exports)
            .appendingPathComponent("ARTPortableLibrary_\(Int(Date().timeIntervalSince1970)).json")
        try data.write(to: exportURL, options: .atomic)
        return exportURL
    }
}

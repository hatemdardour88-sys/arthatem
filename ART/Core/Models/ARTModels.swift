import Foundation
import SwiftData

// MARK: - Domain Enums

enum TrackSourceKind: String, Codable, CaseIterable, Sendable {
    case importedFile = "imported"
    case downloadedAudio = "downloaded"
    case externalFile = "externalFolder"
    case bundledSample = "sample"

    var displayLabel: String {
        switch self {
        case .importedFile: return "Imported"
        case .downloadedAudio: return "Downloaded"
        case .externalFile: return "Folder"
        case .bundledSample: return "Local"
        }
    }
}

enum RepeatMode: String, Codable, CaseIterable, Sendable {
    case off
    case all
    case one

    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }

    var systemImage: String {
        switch self {
        case .off: return "repeat"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }
}

enum DownloadStatus: String, Codable, CaseIterable, Sendable {
    case queued
    case downloading
    case paused
    case completed
    case failed
    case cancelled
}

enum RadioGenre: String, Codable, CaseIterable, Identifiable, Sendable {
    case electronic = "Electronic"
    case house = "House"
    case ambient = "Ambient"
    case jazz = "Jazz"
    case chill = "Chill"
    case indie = "Indie"
    case retro = "Retro"
    case lofi = "Lo-Fi"

    var id: String { rawValue }
}

enum RadioMood: String, Codable, CaseIterable, Identifiable, Sendable {
    case nightDrive = "Night Drive"
    case morningCoffee = "Morning Coffee"
    case lateNight = "Late Night"
    case summer = "Summer"
    case focus = "Focus"
    case relax = "Relax"

    var id: String { rawValue }
}

// MARK: - SwiftData Persistent Entities

@Model
final class TrackEntity {
    @Attribute(.unique) var id: UUID
    var title: String
    var artist: String
    var album: String
    var genre: String
    var duration: Double
    /// Stored relative to App Documents directory so container UUID changes never break file links.
    var fileRelativePath: String
    /// Identifier for the security-scoped folder bookmark used by externally stored tracks.
    var externalFolderID: UUID?
    var artworkRelativePath: String?
    var sourceKindRaw: String
    var fileFormat: String
    var fileSizeBytes: Int64
    var isFavorite: Bool
    var playCount: Int
    var dateAdded: Date
    var lastPlayedAt: Date?

    @Relationship(deleteRule: .cascade, inverse: \PlaylistEntryEntity.track)
    var playlistEntries: [PlaylistEntryEntity] = []

    init(
        id: UUID = UUID(),
        title: String,
        artist: String = "Unknown Artist",
        album: String = "Unknown Album",
        genre: String = "Unknown",
        duration: Double = 0,
        fileRelativePath: String,
        externalFolderID: UUID? = nil,
        artworkRelativePath: String? = nil,
        sourceKind: TrackSourceKind = .importedFile,
        fileFormat: String = "mp3",
        fileSizeBytes: Int64 = 0,
        isFavorite: Bool = false,
        playCount: Int = 0,
        dateAdded: Date = Date(),
        lastPlayedAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.genre = genre
        self.duration = duration
        self.fileRelativePath = fileRelativePath
        self.externalFolderID = externalFolderID
        self.artworkRelativePath = artworkRelativePath
        self.sourceKindRaw = sourceKind.rawValue
        self.fileFormat = fileFormat
        self.fileSizeBytes = fileSizeBytes
        self.isFavorite = isFavorite
        self.playCount = playCount
        self.dateAdded = dateAdded
        self.lastPlayedAt = lastPlayedAt
    }

    var sourceKind: TrackSourceKind {
        get { TrackSourceKind(rawValue: sourceKindRaw) ?? .importedFile }
        set { sourceKindRaw = newValue.rawValue }
    }

    var fileURL: URL? {
        if sourceKind == .externalFile, let externalFolderID {
            return ExternalMusicFolderAccess.shared.fileURL(
                folderID: externalFolderID,
                relativePath: fileRelativePath
            )
        }
        return FileStorageManager.shared.resolveDocumentsURL(relativePath: fileRelativePath)
    }

    var isFileAvailable: Bool {
        guard let url = fileURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }

    var artworkURL: URL? {
        guard let artworkRelativePath else { return nil }
        return FileStorageManager.shared.resolveDocumentsURL(relativePath: artworkRelativePath)
    }
}

@Model
final class PlaylistEntity {
    @Attribute(.unique) var id: UUID
    var name: String
    var summary: String
    var createdAt: Date
    var updatedAt: Date
    var lastPlayedAt: Date?
    var playCount: Int
    var coverImageRelativePath: String?
    var cassetteTemplateRaw: String
    var coverDesignJSON: Data?

    @Relationship(deleteRule: .cascade, inverse: \PlaylistEntryEntity.playlist)
    var entries: [PlaylistEntryEntity] = []

    init(
        id: UUID = UUID(),
        name: String,
        summary: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        lastPlayedAt: Date? = nil,
        playCount: Int = 0,
        coverImageRelativePath: String? = nil,
        cassetteTemplateRaw: String = CassetteTemplate.creamClassic.rawValue,
        coverDesignJSON: Data? = nil
    ) {
        self.id = id
        self.name = name
        self.summary = summary
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.lastPlayedAt = lastPlayedAt
        self.playCount = playCount
        self.coverImageRelativePath = coverImageRelativePath
        self.cassetteTemplateRaw = cassetteTemplateRaw
        self.coverDesignJSON = coverDesignJSON
    }

    var orderedEntries: [PlaylistEntryEntity] {
        entries.sorted { $0.sortIndex < $1.sortIndex }
    }

    var orderedTracks: [TrackEntity] {
        orderedEntries.compactMap { $0.track }
    }

    var totalDuration: Double {
        orderedTracks.reduce(0) { $0 + max(0, $1.duration) }
    }

    var coverImageURL: URL? {
        guard let coverImageRelativePath else { return nil }
        return FileStorageManager.shared.resolveDocumentsURL(relativePath: coverImageRelativePath)
    }

    var cassetteTemplate: CassetteTemplate {
        get { CassetteTemplate(rawValue: cassetteTemplateRaw) ?? .creamClassic }
        set { cassetteTemplateRaw = newValue.rawValue }
    }
}

@Model
final class PlaylistEntryEntity {
    @Attribute(.unique) var id: UUID
    var sortIndex: Int
    var addedAt: Date
    var playlist: PlaylistEntity?
    var track: TrackEntity?

    init(
        id: UUID = UUID(),
        sortIndex: Int,
        addedAt: Date = Date(),
        playlist: PlaylistEntity? = nil,
        track: TrackEntity? = nil
    ) {
        self.id = id
        self.sortIndex = sortIndex
        self.addedAt = addedAt
        self.playlist = playlist
        self.track = track
    }
}

@Model
final class RadioStationEntity {
    @Attribute(.unique) var id: UUID
    var name: String
    var tagline: String
    var streamURLString: String
    var genreRaw: String
    var moodRaw: String?
    var accentHex: String
    var isFavorite: Bool
    var isCustom: Bool
    var lastPlayedAt: Date?

    init(
        id: UUID = UUID(),
        name: String,
        tagline: String,
        streamURLString: String,
        genre: RadioGenre,
        mood: RadioMood? = nil,
        accentHex: String = "#C48A47",
        isFavorite: Bool = false,
        isCustom: Bool = false,
        lastPlayedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.tagline = tagline
        self.streamURLString = streamURLString
        self.genreRaw = genre.rawValue
        self.moodRaw = mood?.rawValue
        self.accentHex = accentHex
        self.isFavorite = isFavorite
        self.isCustom = isCustom
        self.lastPlayedAt = lastPlayedAt
    }

    var genre: RadioGenre {
        get { RadioGenre(rawValue: genreRaw) ?? .electronic }
        set { genreRaw = newValue.rawValue }
    }

    var mood: RadioMood? {
        get { moodRaw.flatMap(RadioMood.init(rawValue:)) }
        set { moodRaw = newValue?.rawValue }
    }

    var streamURL: URL? {
        URL(string: streamURLString)
    }
}

@Model
final class DownloadTaskEntity {
    @Attribute(.unique) var id: UUID
    var sourceURLString: String
    var title: String
    var artist: String
    var album: String
    var fileFormat: String
    var statusRaw: String
    var progress: Double
    var bytesDownloaded: Int64
    var totalBytes: Int64
    var localRelativePath: String?
    var errorMessage: String?
    var createdAt: Date
    var completedAt: Date?

    init(
        id: UUID = UUID(),
        sourceURLString: String,
        title: String,
        artist: String = "Unknown Artist",
        album: String = "Downloads",
        fileFormat: String = "mp3",
        status: DownloadStatus = .queued,
        progress: Double = 0,
        bytesDownloaded: Int64 = 0,
        totalBytes: Int64 = 0,
        localRelativePath: String? = nil,
        errorMessage: String? = nil,
        createdAt: Date = Date(),
        completedAt: Date? = nil
    ) {
        self.id = id
        self.sourceURLString = sourceURLString
        self.title = title
        self.artist = artist
        self.album = album
        self.fileFormat = fileFormat
        self.statusRaw = status.rawValue
        self.progress = progress
        self.bytesDownloaded = bytesDownloaded
        self.totalBytes = totalBytes
        self.localRelativePath = localRelativePath
        self.errorMessage = errorMessage
        self.createdAt = createdAt
        self.completedAt = completedAt
    }

    var status: DownloadStatus {
        get { DownloadStatus(rawValue: statusRaw) ?? .queued }
        set { statusRaw = newValue.rawValue }
    }
}

@Model
final class ListeningEventEntity {
    @Attribute(.unique) var id: UUID
    var trackID: UUID
    var trackTitle: String
    var artist: String
    var album: String
    var genre: String
    var playlistID: UUID?
    var playlistTitle: String?
    var durationListened: Double
    var timestamp: Date

    init(
        id: UUID = UUID(),
        trackID: UUID,
        trackTitle: String,
        artist: String,
        album: String,
        genre: String,
        playlistID: UUID? = nil,
        playlistTitle: String? = nil,
        durationListened: Double,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.trackID = trackID
        self.trackTitle = trackTitle
        self.artist = artist
        self.album = album
        self.genre = genre
        self.playlistID = playlistID
        self.playlistTitle = playlistTitle
        self.durationListened = durationListened
        self.timestamp = timestamp
    }
}

// MARK: - Cassette & Cover Designer Models

enum CassetteTemplate: String, Codable, CaseIterable, Identifiable, Sendable {
    case creamClassic = "Cream Classic"
    case clearSmoke = "Clear Smoke"
    case caramelChrome = "Caramel Chrome"
    case espressoMetal = "Espresso Metal"
    case studioIvory = "Studio IV"

    var id: String { rawValue }
}

enum CoverDesignTemplate: String, Codable, CaseIterable, Identifiable, Sendable {
    case cassetteLabel = "Cassette Label"
    case retroWindow = "90s Window"
    case sunburstStripes = "Sunburst Stripes"
    case studioReel = "Studio Reel"
    case brutalistType = "Editorial Type"
    case matrixGrid = "Pixel Grid"

    var id: String { rawValue }
}

enum CoverTypographyStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case monospace = "Monospace"
    case editorialSerif = "Editorial"
    case boldRounded = "Groovy"

    var id: String { rawValue }
}

enum CoverStampGraphic: String, Codable, CaseIterable, Identifiable, Sendable {
    case none = "None"
    case waveform = "Waveform"
    case cassette = "Cassette"
    case star = "Starburst"
    case hiFi = "HI-FI 90"
    case vinyl = "Reel"

    var id: String { rawValue }
}

struct PlaylistCoverDesign: Codable, Equatable, Sendable {
    var template: CoverDesignTemplate = .cassetteLabel
    var backgroundHex: String = "#F6EFE2"
    var accentHex: String = "#C48A47"
    var textHex: String = "#16120F"
    var titleText: String = "SIDE A MIX"
    var subtitleText: String = "A.R.T. CHROME 90"
    var typography: CoverTypographyStyle = .monospace
    var stamp: CoverStampGraphic = .waveform
    var cassetteTemplate: CassetteTemplate = .creamClassic
    var importedImageRelativePath: String?
    var imageScale: Double = 1.0
    var imageOffsetX: Double = 0.0
    var imageOffsetY: Double = 0.0
}

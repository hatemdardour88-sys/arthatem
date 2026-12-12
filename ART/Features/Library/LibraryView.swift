import SwiftData
import SwiftUI

enum LibrarySegment: String, CaseIterable, Identifiable {
    case allSongs = "All Songs"
    case downloaded = "Downloaded"
    case imported = "Imported"
    case recentlyPlayed = "Recent"
    case favorites = "Favorites"
    case albums = "Albums"
    case artists = "Artists"
    case radioFavorites = "Radio"

    var id: String { rawValue }
}

struct LibraryView: View {
    @Environment(\.artPalette) private var palette
    @Environment(\.modelContext) private var modelContext
    @ObservedObject var audioEngine: ARTAudioEngine
    @ObservedObject var downloadManager: DownloadManager

    @Query(sort: \TrackEntity.dateAdded, order: .reverse) private var tracks: [TrackEntity]
    @Query(sort: \RadioStationEntity.name) private var stations: [RadioStationEntity]

    @State private var selectedSegment: LibrarySegment = .allSongs
    @State private var showImporter = false
    @State private var showDownloadsSheet = false
    @State private var showRadioSheet = false
    @State private var playlistTargetTrack: TrackEntity?
    @State private var importError: String?
    @State private var importSummary: String?
    @State private var isImportingFolder = false
    @State private var visibleTrackLimit = 80

    // Derived library collections are rebuilt only when the underlying library changes,
    // not for every playback-time or visualizer publication.
    @State private var cachedTracks: [TrackEntity] = []
    @State private var cachedDownloadedTracks: [TrackEntity] = []
    @State private var cachedImportedTracks: [TrackEntity] = []
    @State private var cachedRecentTracks: [TrackEntity] = []
    @State private var cachedFavoriteTracks: [TrackEntity] = []
    @State private var cachedAlbumGroups: [(name: String, tracks: [TrackEntity])] = []
    @State private var cachedArtistGroups: [(name: String, tracks: [TrackEntity])] = []

    private var visibleDisplayedTracks: [TrackEntity] {
        Array(displayedTracks.prefix(visibleTrackLimit))
    }

    private var displayedTracks: [TrackEntity] {
        switch selectedSegment {
        case .allSongs:
            return cachedTracks
        case .downloaded:
            return cachedDownloadedTracks
        case .imported:
            return cachedImportedTracks
        case .recentlyPlayed:
            return cachedRecentTracks
        case .favorites:
            return cachedFavoriteTracks
        case .albums, .artists, .radioFavorites:
            return []
        }
    }

    private var groupedAlbums: [(name: String, tracks: [TrackEntity])] {
        cachedAlbumGroups
    }

    private var groupedArtists: [(name: String, tracks: [TrackEntity])] {
        cachedArtistGroups
    }

    private func rebuildLibraryCaches() {
        cachedTracks = tracks
        cachedDownloadedTracks = tracks.filter { $0.sourceKind == .downloadedAudio }
        cachedImportedTracks = tracks.filter {
            $0.sourceKind == .importedFile || $0.sourceKind == .externalFile
        }
        cachedRecentTracks = tracks
            .filter { $0.lastPlayedAt != nil }
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
        cachedFavoriteTracks = tracks.filter(\\.isFavorite)

        let albums = Dictionary(grouping: tracks, by: \\.album)
        cachedAlbumGroups = albums.keys.sorted().map { ($0, albums[$0] ?? []) }

        let artists = Dictionary(grouping: tracks, by: \\.artist)
        cachedArtistGroups = artists.keys.sorted().map { ($0, artists[$0] ?? []) }
    }

    private func rebuildRecentTrackCache() {
        cachedRecentTracks = tracks
            .filter { $0.lastPlayedAt != nil }
            .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
    }

    private var favoriteStations: [RadioStationEntity] {
        stations.filter(\.isFavorite)
    }

    var body: some View {
        NavigationStack {
            ZStack {
                RetroGrainBackground()

                VStack(spacing: 10) {
                    // Horizontal category tabs
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(LibrarySegment.allCases) { segment in
                                Button {
                                    selectedSegment = segment
                                } label: {
                                    RetroBadge(text: segment.rawValue, highlighted: selectedSegment == segment)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                    }
                    .padding(.top, 8)

                    if isImportingFolder {
                        ProgressView("Indexing music folder…")
                            .font(ARTFonts.body(12))
                            .padding(.horizontal)
                    }

                    if let importError {
                        RetroWindowPanel(title: "Folder Access Error") {
                            Text(importError)
                                .font(ARTFonts.mono(11))
                                .foregroundStyle(palette.errorTerracotta)
                        }
                        .padding(.horizontal)
                    }

                    if let importSummary {
                        RetroWindowPanel(title: "Library Updated") {
                            Text(importSummary)
                                .font(ARTFonts.mono(11))
                                .foregroundStyle(palette.secondaryText)
                        }
                        .padding(.horizontal)
                    }

                    ScrollView {
                        LazyVStack(spacing: 10) {
                            switch selectedSegment {
                            case .albums:
                                if groupedAlbums.isEmpty {
                                    emptyLibraryView
                                } else {
                                    ForEach(groupedAlbums, id: \.name) { album in
                                        RetroWindowPanel(title: album.name, badge: "\(album.tracks.count) tracks") {
                                            LazyVStack(spacing: 8) {
                                                ForEach(album.tracks) { track in
                                                    row(for: track, contextList: album.tracks)
                                                }
                                            }
                                        }
                                    }
                                }
                            case .artists:
                                if groupedArtists.isEmpty {
                                    emptyLibraryView
                                } else {
                                    ForEach(groupedArtists, id: \.name) { artist in
                                        RetroWindowPanel(title: artist.name, badge: "\(artist.tracks.count) tracks") {
                                            LazyVStack(spacing: 8) {
                                                ForEach(artist.tracks) { track in
                                                    row(for: track, contextList: artist.tracks)
                                                }
                                            }
                                        }
                                    }
                                }
                            case .radioFavorites:
                                if favoriteStations.isEmpty {
                                    RetroEmptyStateView(
                                        systemImage: "radio",
                                        title: "No Favorite Stations",
                                        message: "Star stations in Radio Mode to pin them here.",
                                        buttonTitle: "Open Radio Mode"
                                    ) {
                                        showRadioSheet = true
                                    }
                                } else {
                                    ForEach(favoriteStations) { station in
                                        Button {
                                            audioEngine.playRadioStation(station)
                                        } label: {
                                            RetroWindowPanel(title: station.genre.rawValue, badge: station.mood?.rawValue) {
                                                HStack {
                                                    Image(systemName: "radio")
                                                        .foregroundStyle(palette.caramelAccent)
                                                    VStack(alignment: .leading, spacing: 2) {
                                                        Text(station.name)
                                                            .font(ARTFonts.body(15, weight: .bold))
                                                            .foregroundStyle(palette.primaryText)
                                                        Text(station.tagline)
                                                            .font(ARTFonts.body(12))
                                                            .foregroundStyle(palette.secondaryText)
                                                    }
                                                    Spacer()
                                                    Image(systemName: "play.fill")
                                                        .foregroundStyle(palette.caramelAccent)
                                                }
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            default:
                                if displayedTracks.isEmpty {
                                    emptyLibraryView
                                } else {
                                    ForEach(visibleDisplayedTracks) { track in
                                        row(for: track, contextList: displayedTracks)
                                    }
                                }
                            }

                            if selectedSegment != .albums && selectedSegment != .artists && selectedSegment != .radioFavorites && visibleTrackLimit < displayedTracks.count {
                                Button {
                                    visibleTrackLimit = min(visibleTrackLimit + 80, displayedTracks.count)
                                } label: {
                                    HStack(spacing: 8) {
                                        Text("Load More Tracks")
                                        Text("(\(visibleTrackLimit) of \(displayedTracks.count))")
                                            .foregroundStyle(palette.secondaryText)
                                    }
                                    .font(ARTFonts.mono(11, weight: .semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 14)
                                    .background(palette.panelSurface)
                                    .overlay(Rectangle().stroke(palette.espressoBorder, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 84)
                    }
                }
            }
            .onAppear {
                rebuildLibraryCaches()
            }
            .onChange(of: tracks.count) { _, _ in
                rebuildLibraryCaches()
                visibleTrackLimit = 80
            }
            .onChange(of: audioEngine.currentItem?.id) { _, _ in
                rebuildRecentTrackCache()
            }
            .onChange(of: selectedSegment) { _, _ in
                visibleTrackLimit = 80
            }
            .navigationTitle("Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showDownloadsSheet = true
                    } label: {
                        Label("Downloads", systemImage: "arrow.down.circle")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        importError = nil
                        importSummary = nil
                        showImporter = true
                    } label: {
                        Label("Music Folder", systemImage: "folder.badge.plus")
                    }
                    .disabled(isImportingFolder)
                }
            }
            .artAudioFolderImporter(isPresented: $showImporter) { folderURL in
                Task {
                    isImportingFolder = true
                    importError = nil
                    importSummary = nil
                    defer { isImportingFolder = false }
                    do {
                        let repo = LibraryRepository(modelContext: modelContext)
                        let imported = try await repo.importAudioFolder(at: folderURL)
                        importSummary = imported.isEmpty
                            ? "This folder is already indexed. Your original files remain untouched."
                            : "\(imported.count) tracks indexed. Audio remains in its original folder."
                    } catch {
                        importError = error.localizedDescription
                    }
                }
            }
            .sheet(isPresented: $showDownloadsSheet) {
                DownloadsView(downloadManager: downloadManager)
            }
            .sheet(isPresented: $showRadioSheet) {
                RadioView(audioEngine: audioEngine)
            }
            .sheet(item: $playlistTargetTrack) { track in
                AddToPlaylistSheet(track: track)
            }
        }
    }

    private var emptyLibraryView: some View {
        RetroEmptyStateView(
            systemImage: "music.note.house",
            title: "No Audio Tracks",
            message: "Choose a music folder in Files. A.R.T. indexes supported audio files without copying them into app storage.",
            buttonTitle: "Choose Music Folder"
        ) {
            showImporter = true
        }
    }

    @ViewBuilder
    private func row(for track: TrackEntity, contextList: [TrackEntity]) -> some View {
        TrackRowView(
            track: track,
            isCurrent: audioEngine.currentItem?.id == track.id,
            onPlay: { audioEngine.playTrack(track, in: contextList) },
            onToggleFavorite: {
                LibraryRepository(modelContext: modelContext).toggleFavorite(track: track)
                cachedFavoriteTracks = tracks.filter(\\.isFavorite)
            },
            onPlayNext: { audioEngine.enqueueNext(track) },
            onAddToQueue: { audioEngine.appendToQueue(track) },
            onAddToPlaylist: { playlistTargetTrack = track },
            onDelete: {
                LibraryRepository(modelContext: modelContext).deleteTrack(track)
            }
        )
    }
}

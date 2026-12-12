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
    @State private var visibleTrackLimit = 80

    private var visibleDisplayedTracks: [TrackEntity] {
        Array(displayedTracks.prefix(visibleTrackLimit))
    }

    private var displayedTracks: [TrackEntity] {
        switch selectedSegment {
        case .allSongs:
            return tracks
        case .downloaded:
            return tracks.filter { $0.sourceKind == .downloadedAudio }
        case .imported:
            return tracks.filter { $0.sourceKind == .importedFile }
        case .recentlyPlayed:
            return tracks
                .filter { $0.lastPlayedAt != nil }
                .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
        case .favorites:
            return tracks.filter(\.isFavorite)
        case .albums, .artists, .radioFavorites:
            return []
        }
    }

    private var groupedAlbums: [(name: String, tracks: [TrackEntity])] {
        let grouped = Dictionary(grouping: tracks, by: \.album)
        return grouped.keys.sorted().map { ($0, grouped[$0] ?? []) }
    }

    private var groupedArtists: [(name: String, tracks: [TrackEntity])] {
        let grouped = Dictionary(grouping: tracks, by: \.artist)
        return grouped.keys.sorted().map { ($0, grouped[$0] ?? []) }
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

                    if let importError {
                        RetroWindowPanel(title: "Import Error") {
                            Text(importError)
                                .font(ARTFonts.mono(11))
                                .foregroundStyle(palette.errorTerracotta)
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
                                        Text("(\\(visibleTrackLimit) of \\(displayedTracks.count))")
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
                        showImporter = true
                    } label: {
                        Label("Import", systemImage: "folder.badge.plus")
                    }
                }
            }
            .artAudioFileImporter(isPresented: $showImporter) { urls in
                Task {
                    do {
                        importError = nil
                        let repo = LibraryRepository(modelContext: modelContext)
                        _ = try await repo.importAudioFiles(urls: urls)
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
            message: "Use the Import button to pick MP3, M4A, WAV, or FLAC files from the iOS Files app.",
            buttonTitle: "Import from Files"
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
            onToggleFavorite: { LibraryRepository(modelContext: modelContext).toggleFavorite(track: track) },
            onPlayNext: { audioEngine.enqueueNext(track) },
            onAddToQueue: { audioEngine.appendToQueue(track) },
            onAddToPlaylist: { playlistTargetTrack = track },
            onDelete: {
                LibraryRepository(modelContext: modelContext).deleteTrack(track)
            }
        )
    }
}

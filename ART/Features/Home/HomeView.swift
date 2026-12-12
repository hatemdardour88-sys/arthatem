import SwiftData
import SwiftUI

struct HomeView: View {
    @Environment(\.artPalette) private var palette
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var appState: AppState
    @ObservedObject var audioEngine: ARTAudioEngine

    @Query(sort: \TrackEntity.dateAdded, order: .reverse) private var allTracks: [TrackEntity]
    @Query(sort: \PlaylistEntity.updatedAt, order: .reverse) private var allPlaylists: [PlaylistEntity]
    @Query(sort: \RadioStationEntity.name) private var radioStations: [RadioStationEntity]

    @State private var showImporter = false
    @State private var showRadioSheet = false
    @State private var showStatsSheet = false
    @State private var importError: String?
    @State private var isImportingFolder = false

    @State private var cachedRecentlyPlayedTracks: [TrackEntity] = []
    @State private var cachedRecentlyAddedTracks: [TrackEntity] = []
    @State private var cachedRecentlyImportedTracks: [TrackEntity] = []
    @State private var cachedFavoriteTracks: [TrackEntity] = []
    @State private var cachedRecommendedTracks: [TrackEntity] = []
    @State private var cachedRecentPlaylists: [PlaylistEntity] = []

    private var recentlyPlayedTracks: [TrackEntity] { cachedRecentlyPlayedTracks }
    private var recentlyAddedTracks: [TrackEntity] { cachedRecentlyAddedTracks }
    private var recentlyImportedTracks: [TrackEntity] { cachedRecentlyImportedTracks }
    private var favoriteTracks: [TrackEntity] { cachedFavoriteTracks }
    private var recentPlaylists: [PlaylistEntity] { cachedRecentPlaylists }
    private var recommendedTracks: [TrackEntity] { cachedRecommendedTracks }

    private func rebuildHomeCaches() {
        cachedRecentlyPlayedTracks = Array(
            allTracks
                .filter { $0.lastPlayedAt != nil }
                .sorted { ($0.lastPlayedAt ?? .distantPast) > ($1.lastPlayedAt ?? .distantPast) }
                .prefix(8)
        )
        cachedRecentlyAddedTracks = Array(allTracks.prefix(8))
        cachedRecentlyImportedTracks = Array(
            allTracks
                .filter { $0.sourceKind == .importedFile || $0.sourceKind == .externalFile }
                .prefix(8)
        )
        cachedFavoriteTracks = Array(allTracks.filter(\\.isFavorite).prefix(8))

        let favoriteGenres = Set(allTracks.filter(\\.isFavorite).map(\\.genre))
        cachedRecommendedTracks = Array(
            allTracks
                .sorted { lhs, rhs in
                    let lhsScore = (favoriteGenres.contains(lhs.genre) ? 2 : 0) + (lhs.isFavorite ? 1 : 0)
                    let rhsScore = (favoriteGenres.contains(rhs.genre) ? 2 : 0) + (rhs.isFavorite ? 1 : 0)
                    if lhsScore != rhsScore { return lhsScore > rhsScore }
                    return lhs.playCount < rhs.playCount
                }
                .prefix(6)
        )
        cachedRecentPlaylists = Array(
            allPlaylists
                .sorted { ($0.lastPlayedAt ?? $0.updatedAt) > ($1.lastPlayedAt ?? $1.updatedAt) }
                .prefix(6)
        )
    }

    var body: some View {
        NavigationStack {
            ZStack {
                RetroGrainBackground()

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        // Top Retro Console Header & Quick Player Access
                        RetroWindowPanel(title: "A.R.T. Analog Audio System", badge: "HI-FI 90") {
                            VStack(alignment: .leading, spacing: 12) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text("Good Listening.")
                                            .font(ARTFonts.display(26))
                                            .foregroundStyle(palette.primaryText)
                                        Text("\(allTracks.count) local tracks • \(allPlaylists.count) cassettes")
                                            .font(ARTFonts.mono(11))
                                            .foregroundStyle(palette.secondaryText)
                                    }
                                    Spacer()
                                    Button {
                                        showStatsSheet = true
                                    } label: {
                                        Image(systemName: "chart.bar.xaxis")
                                            .font(.system(size: 16, weight: .bold))
                                    }
                                    .buttonStyle(RetroButtonStyle())
                                }

                                HStack(spacing: 10) {
                                    Button {
                                        if audioEngine.currentItem != nil {
                                            appState.isPlayerPresented = true
                                        } else if let first = allTracks.first(where: \.isFileAvailable) {
                                            audioEngine.playTrack(first, in: allTracks)
                                            appState.isPlayerPresented = true
                                        } else {
                                            showImporter = true
                                        }
                                    } label: {
                                        Label(audioEngine.currentItem != nil ? "Open Player" : "Quick Play", systemImage: "play.fill")
                                    }
                                    .buttonStyle(RetroButtonStyle(prominent: true))

                                    Button {
                                        let playable = allTracks.filter(\.isFileAvailable)
                                        if let first = playable.randomElement() {
                                            audioEngine.isShuffled = true
                                            audioEngine.playTrack(first, in: playable)
                                        }
                                    } label: {
                                        Label("Shuffle", systemImage: "shuffle")
                                    }
                                    .buttonStyle(RetroButtonStyle())
                                    .disabled(allTracks.isEmpty)

                                    Button {
                                        showImporter = true
                                    } label: {
                                        Image(systemName: "folder.badge.plus")
                                    }
                                    .buttonStyle(RetroButtonStyle())
                                }
                            }
                        }

                        if let importError {
                            RetroWindowPanel(title: "Folder Access Error") {
                                Text(importError)
                                    .font(ARTFonts.mono(11))
                                    .foregroundStyle(palette.errorTerracotta)
                            }
                        }

                        if isImportingFolder {
                            ProgressView("Indexing music folder…")
                                .font(ARTFonts.body(12))
                        }

                        if allTracks.isEmpty {
                            RetroEmptyStateView(
                                systemImage: "opticaldisc",
                                title: "Your Tape Shelf Is Empty",
                                message: "Choose a music folder in Files. A.R.T. indexes supported audio files without copying them into app storage.",
                                buttonTitle: "Choose Music Folder"
                            ) {
                                showImporter = true
                            }
                        }

                        if !recentlyPlayedTracks.isEmpty {
                            trackCarousel(title: "Recently Played", tracks: recentlyPlayedTracks)
                        }

                        if !recentPlaylists.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                RetroSectionHeader(title: "Recently Played Cassettes", actionTitle: "All") {
                                    appState.selectedTab = .playlists
                                }
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 12) {
                                        ForEach(recentPlaylists) { playlist in
                                            Button {
                                                audioEngine.playPlaylist(playlist)
                                            } label: {
                                                VStack(alignment: .leading, spacing: 6) {
                                                    CassetteView(
                                                        title: playlist.name,
                                                        subtitle: "\(playlist.orderedTracks.count) TRACKS",
                                                        template: playlist.cassetteTemplate,
                                                        isPlaying: audioEngine.isPlaying && audioEngine.activePlaylistID == playlist.id,
                                                        compact: true
                                                    )
                                                    .frame(width: 175)

                                                    Text(playlist.name)
                                                        .font(ARTFonts.body(13, weight: .bold))
                                                        .foregroundStyle(palette.primaryText)
                                                        .lineLimit(1)
                                                }
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }
                        }

                        if !favoriteTracks.isEmpty {
                            trackCarousel(title: "Favorites", tracks: favoriteTracks)
                        }

                        if !recentlyImportedTracks.isEmpty {
                            trackCarousel(title: "Recently Imported", tracks: recentlyImportedTracks)
                        }

                        if !recentlyAddedTracks.isEmpty {
                            trackCarousel(title: "Recently Added", tracks: recentlyAddedTracks)
                        }

                        if !recommendedTracks.isEmpty {
                            trackCarousel(title: "Recommended Mix", tracks: recommendedTracks)
                        }

                        // Radio Stations Strip
                        VStack(alignment: .leading, spacing: 10) {
                            RetroSectionHeader(
                                title: "Radio Mode",
                                subtitle: "Continuous genre & mood streams",
                                actionTitle: "All Stations"
                            ) {
                                showRadioSheet = true
                            }

                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(radioStations.prefix(6)) { station in
                                        Button {
                                            audioEngine.playRadioStation(station)
                                        } label: {
                                            RetroWindowPanel(title: station.genre.rawValue, badge: station.mood?.rawValue) {
                                                VStack(alignment: .leading, spacing: 6) {
                                                    HStack {
                                                        Image(systemName: "radio")
                                                            .foregroundStyle(palette.caramelAccent)
                                                        Spacer()
                                                        if station.isFavorite {
                                                            Image(systemName: "heart.fill")
                                                                .font(.caption)
                                                                .foregroundStyle(palette.caramelAccent)
                                                        }
                                                    }
                                                    Text(station.name)
                                                        .font(ARTFonts.title(15))
                                                        .foregroundStyle(palette.primaryText)
                                                        .lineLimit(1)
                                                    Text(station.tagline)
                                                        .font(ARTFonts.body(12))
                                                        .foregroundStyle(palette.secondaryText)
                                                        .lineLimit(2)
                                                }
                                                .frame(width: 180, alignment: .leading)
                                            }
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding()
                    .padding(.bottom, 76)
                }
            }
            .navigationTitle("A.R.T.")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                rebuildHomeCaches()
            }
            .onChange(of: allTracks.count) { _, _ in
                rebuildHomeCaches()
            }
            .onChange(of: allPlaylists.count) { _, _ in
                rebuildHomeCaches()
            }
            .onChange(of: audioEngine.currentItem?.id) { _, _ in
                rebuildHomeCaches()
            }
            .artAudioFolderImporter(isPresented: $showImporter) { folderURL in
                Task {
                    isImportingFolder = true
                    importError = nil
                    defer { isImportingFolder = false }
                    do {
                        let repo = LibraryRepository(modelContext: modelContext)
                        _ = try await repo.importAudioFolder(at: folderURL)
                        rebuildHomeCaches()
                    } catch {
                        importError = error.localizedDescription
                    }
                }
            }
            .sheet(isPresented: $showRadioSheet) {
                RadioView(audioEngine: audioEngine)
            }
            .sheet(isPresented: $showStatsSheet) {
                ListeningStatsView()
            }
        }
    }

    @ViewBuilder
    private func trackCarousel(title: String, tracks: [TrackEntity]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            RetroSectionHeader(title: title)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(tracks) { track in
                        Button {
                            audioEngine.playTrack(track, in: tracks)
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                TrackArtworkThumbnail(artworkURL: track.artworkURL, size: 120)
                                Text(track.title)
                                    .font(ARTFonts.body(13, weight: .bold))
                                    .foregroundStyle(palette.primaryText)
                                    .lineLimit(1)
                                Text(track.artist)
                                    .font(ARTFonts.mono(10))
                                    .foregroundStyle(palette.secondaryText)
                                    .lineLimit(1)
                            }
                            .frame(width: 120, alignment: .leading)
                            .padding(8)
                            .background(palette.elevatedSurface)
                            .overlay(Rectangle().stroke(palette.espressoBorder, lineWidth: 1.2))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }
}

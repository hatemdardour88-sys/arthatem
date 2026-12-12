import SwiftData
import SwiftUI

struct SearchView: View {
    @Environment(\\.artPalette) private var palette
    @Environment(\\.modelContext) private var modelContext
    @ObservedObject var audioEngine: ARTAudioEngine

    @Query(sort: \\TrackEntity.title) private var tracks: [TrackEntity]
    @Query(sort: \\PlaylistEntity.name) private var playlists: [PlaylistEntity]
    @Query(sort: \\RadioStationEntity.name) private var stations: [RadioStationEntity]

    @State private var query = ""
    @State private var resultLimit = 80

    private var normalizedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var filteredTracks: [TrackEntity] {
        guard !normalizedQuery.isEmpty else { return tracks }
        return tracks.filter {
            $0.title.localizedStandardContains(normalizedQuery)
                || $0.artist.localizedStandardContains(normalizedQuery)
                || $0.album.localizedStandardContains(normalizedQuery)
                || $0.genre.localizedStandardContains(normalizedQuery)
        }
    }

    private var visibleTracks: [TrackEntity] {
        Array(filteredTracks.prefix(resultLimit))
    }

    private var filteredPlaylists: [PlaylistEntity] {
        guard !normalizedQuery.isEmpty else { return [] }
        return playlists.filter { $0.name.localizedStandardContains(normalizedQuery) }
    }

    private var filteredStations: [RadioStationEntity] {
        guard !normalizedQuery.isEmpty else { return [] }
        return stations.filter {
            $0.name.localizedStandardContains(normalizedQuery)
                || $0.genre.rawValue.localizedStandardContains(normalizedQuery)
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                RetroGrainBackground()

                VStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(palette.caramelAccent)
                        TextField("Search songs, artists, albums…", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)

                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(palette.secondaryText)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                    .background(palette.elevatedSurface)
                    .overlay(Rectangle().stroke(palette.espressoBorder, lineWidth: 1.5))
                    .padding(.horizontal)

                    ScrollView {
                        LazyVStack(spacing: 14) {
                            if !filteredPlaylists.isEmpty {
                                RetroWindowPanel(title: "Playlists", badge: "\\(filteredPlaylists.count)") {
                                    VStack(spacing: 8) {
                                        ForEach(filteredPlaylists) { playlist in
                                            Button {
                                                audioEngine.playPlaylist(playlist)
                                            } label: {
                                                HStack {
                                                    Image(systemName: "music.note.list")
                                                        .foregroundStyle(palette.caramelAccent)
                                                    Text(playlist.name)
                                                        .font(ARTFonts.body(14, weight: .semibold))
                                                        .foregroundStyle(palette.primaryText)
                                                    Spacer()
                                                    Text("\\(playlist.orderedTracks.count) tracks")
                                                        .font(ARTFonts.mono(11))
                                                        .foregroundStyle(palette.secondaryText)
                                                }
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }

                            if !filteredStations.isEmpty {
                                RetroWindowPanel(title: "Radio Stations", badge: "\\(filteredStations.count)") {
                                    VStack(spacing: 8) {
                                        ForEach(filteredStations) { station in
                                            Button {
                                                audioEngine.playRadioStation(station)
                                            } label: {
                                                HStack {
                                                    Image(systemName: "radio")
                                                        .foregroundStyle(palette.caramelAccent)
                                                    Text(station.name)
                                                        .font(ARTFonts.body(14, weight: .semibold))
                                                        .foregroundStyle(palette.primaryText)
                                                    Spacer()
                                                    RetroBadge(text: station.genre.rawValue)
                                                }
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                            }

                            if filteredTracks.isEmpty {
                                RetroEmptyStateView(
                                    systemImage: "music.note",
                                    title: "No Local Matches",
                                    message: "Try another song, artist, album, or genre."
                                )
                            } else {
                                VStack(spacing: 8) {
                                    ForEach(visibleTracks) { track in
                                        TrackRowView(
                                            track: track,
                                            isCurrent: audioEngine.currentItem?.id == track.id,
                                            onPlay: { audioEngine.playTrack(track, in: filteredTracks) },
                                            onToggleFavorite: {
                                                LibraryRepository(modelContext: modelContext).toggleFavorite(track: track)
                                            },
                                            onPlayNext: { audioEngine.enqueueNext(track) },
                                            onAddToQueue: { audioEngine.appendToQueue(track) }
                                        )
                                    }
                                }

                                if resultLimit < filteredTracks.count {
                                    Button {
                                        resultLimit = min(resultLimit + 80, filteredTracks.count)
                                    } label: {
                                        Text("Load More (\\(resultLimit) of \\(filteredTracks.count))")
                                            .font(ARTFonts.mono(11, weight: .semibold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 14)
                                            .background(palette.panelSurface)
                                            .overlay(Rectangle().stroke(palette.espressoBorder, lineWidth: 1))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.horizontal)
                        .padding(.bottom, 80)
                    }
                }
                .padding(.top, 8)
            }
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: query) { _, _ in
                resultLimit = 80
            }
        }
    }
}

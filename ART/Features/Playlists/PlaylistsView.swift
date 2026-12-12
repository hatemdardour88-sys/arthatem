import ImageIO
import SwiftData
import SwiftUI

struct PlaylistsView: View {
    @Environment(\.artPalette) private var palette
    @Environment(\.modelContext) private var modelContext
    @ObservedObject var audioEngine: ARTAudioEngine

    @Query(sort: \PlaylistEntity.updatedAt, order: .reverse) private var playlists: [PlaylistEntity]

    @State private var showCreateAlert = false
    @State private var newName = ""
    @State private var newSummary = ""
    @State private var selectedTemplate: CassetteTemplate = .creamClassic

    var body: some View {
        NavigationStack {
            ZStack {
                RetroGrainBackground()

                ScrollView {
                    VStack(spacing: 14) {
                        if playlists.isEmpty {
                            RetroEmptyStateView(
                                systemImage: "music.note.list",
                                title: "No Cassettes Yet",
                                message: "Create unlimited local playlists, design custom retro cassette artwork, and listen completely offline.",
                                buttonTitle: "Create Playlist"
                            ) {
                                showCreateAlert = true
                            }
                        } else {
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                                ForEach(playlists) { playlist in
                                    NavigationLink {
                                        PlaylistDetailView(playlist: playlist, audioEngine: audioEngine)
                                    } label: {
                                        PlaylistCardView(
                                            playlist: playlist,
                                            isPlaying: audioEngine.isPlaying && audioEngine.activePlaylistID == playlist.id
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding()
                    .padding(.bottom, 80)
                }
            }
            .navigationTitle("Playlists")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showCreateAlert = true
                    } label: {
                        Label("New Tape", systemImage: "plus")
                    }
                }
            }
            .sheet(isPresented: $showCreateAlert) {
                NavigationStack {
                    Form {
                        Section("New Cassette Playlist") {
                            TextField("Playlist Title", text: $newName)
                            TextField("Subtitle or Notes", text: $newSummary)
                            Picker("Cassette Shell", selection: $selectedTemplate) {
                                ForEach(CassetteTemplate.allCases) { tpl in
                                    Text(tpl.rawValue).tag(tpl)
                                }
                            }
                        }
                    }
                    .navigationTitle("New Playlist")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { showCreateAlert = false }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Create") {
                                LibraryRepository(modelContext: modelContext).createPlaylist(
                                    name: newName,
                                    summary: newSummary,
                                    cassetteTemplate: selectedTemplate
                                )
                                newName = ""
                                newSummary = ""
                                showCreateAlert = false
                            }
                            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
            }
        }
    }
}

struct PlaylistCardView: View {
    @Environment(\.artPalette) private var palette
    let playlist: PlaylistEntity
    let isPlaying: Bool

    var body: some View {
        RetroWindowPanel(title: "TAPE", badge: "\(playlist.orderedTracks.count)", padding: 10) {
            VStack(alignment: .leading, spacing: 8) {
                if let coverURL = playlist.coverImageURL {
                    PlaylistCoverThumbnail(url: coverURL)
                        .frame(height: 110)
                        .overlay(Rectangle().stroke(palette.espressoBorder, lineWidth: 1.2))
                } else {
                    CassetteView(
                        title: playlist.name,
                        subtitle: "\(playlist.orderedTracks.count) TRACKS",
                        template: playlist.cassetteTemplate,
                        isPlaying: isPlaying,
                        compact: true
                    )
                }

                Text(playlist.name)
                    .font(ARTFonts.body(14, weight: .bold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)

                Text(TimeFormatter.string(from: playlist.totalDuration))
                    .font(ARTFonts.mono(10))
                    .foregroundStyle(palette.secondaryText)
            }
        }
    }
}


private struct PlaylistCoverThumbnail: View {
    @Environment(\.artPalette) private var palette
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    palette.panelSurface
                    Image(systemName: "music.note.list")
                        .font(.system(size: 28))
                        .foregroundStyle(palette.caramelAccent)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 110)
        .clipped()
        .task(id: url) {
            image = nil
            let loaded = await Task.detached(priority: .utility) { () -> UIImage? in
                guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 480
                ]
                guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                    return nil
                }
                return UIImage(cgImage: thumbnail)
            }.value
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}

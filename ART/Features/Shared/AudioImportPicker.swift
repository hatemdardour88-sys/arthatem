import SwiftData
import SwiftUI
import UniformTypeIdentifiers

extension View {
    func artAudioFolderImporter(
        isPresented: Binding<Bool>,
        onImported: @escaping (URL) -> Void
    ) -> some View {
        self.fileImporter(
            isPresented: isPresented,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let folderURL = urls.first {
                onImported(folderURL)
            }
        }
    }
}

struct AddToPlaylistSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.artPalette) private var palette
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \PlaylistEntity.updatedAt, order: .reverse) private var playlists: [PlaylistEntity]

    let track: TrackEntity
    @State private var newPlaylistName: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                RetroGrainBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        RetroWindowPanel(title: "Create New Tape") {
                            HStack(spacing: 8) {
                                TextField("Playlist name...", text: $newPlaylistName)
                                    .textFieldStyle(.roundedBorder)
                                Button("Create & Add") {
                                    let repo = LibraryRepository(modelContext: modelContext)
                                    let created = repo.createPlaylist(name: newPlaylistName)
                                    repo.addTracks([track], to: created)
                                    dismiss()
                                }
                                .buttonStyle(RetroButtonStyle(prominent: true))
                                .disabled(newPlaylistName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }

                        RetroWindowPanel(title: "Existing Playlists", badge: "\(playlists.count)") {
                            if playlists.isEmpty {
                                Text("No playlists yet. Create your first cassette above.")
                                    .font(ARTFonts.body(13))
                                    .foregroundStyle(palette.secondaryText)
                            } else {
                                VStack(spacing: 8) {
                                    ForEach(playlists) { playlist in
                                        Button {
                                            let repo = LibraryRepository(modelContext: modelContext)
                                            repo.addTracks([track], to: playlist)
                                            dismiss()
                                        } label: {
                                            HStack {
                                                Image(systemName: "music.note.list")
                                                    .foregroundStyle(palette.caramelAccent)
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(playlist.name)
                                                        .font(ARTFonts.body(15, weight: .semibold))
                                                        .foregroundStyle(palette.primaryText)
                                                    Text("\(playlist.orderedTracks.count) tracks")
                                                        .font(ARTFonts.mono(11))
                                                        .foregroundStyle(palette.secondaryText)
                                                }
                                                Spacer()
                                                Image(systemName: "plus.circle")
                                                    .foregroundStyle(palette.caramelAccent)
                                            }
                                            .padding(10)
                                            .background(palette.panelSurface)
                                            .overlay(Rectangle().stroke(palette.subtleDivider, lineWidth: 1))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding()
                }
            }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
    }
}

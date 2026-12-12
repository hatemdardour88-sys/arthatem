import SwiftUI

struct MainTabView: View {
    @Environment(\.artPalette) private var palette
    @EnvironmentObject private var appState: AppState
    @ObservedObject var audioEngine: ARTAudioEngine
    @ObservedObject var downloadManager: DownloadManager

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $appState.selectedTab) {
                HomeView(audioEngine: audioEngine)
                    .tabItem {
                        Label("Home", systemImage: "house")
                    }
                    .tag(ARTTab.home)

                SearchView(audioEngine: audioEngine)
                    .tabItem {
                        Label("Search", systemImage: "magnifyingglass")
                    }
                    .tag(ARTTab.search)

                LibraryView(audioEngine: audioEngine, downloadManager: downloadManager)
                    .tabItem {
                        Label("Library", systemImage: "music.note.list")
                    }
                    .tag(ARTTab.library)

                PlaylistsView(audioEngine: audioEngine)
                    .tabItem {
                        Label("Playlists", systemImage: "music.note.list")
                    }
                    .tag(ARTTab.playlists)

                SettingsView(audioEngine: audioEngine, downloadManager: downloadManager)
                    .tabItem {
                        Label("Settings", systemImage: "gearshape")
                    }
                    .tag(ARTTab.settings)
            }
            .tint(palette.caramelAccent)

            if audioEngine.currentItem != nil {
                MiniPlayerBar(audioEngine: audioEngine) {
                    appState.isPlayerPresented = true
                }
                .padding(.bottom, 52)
            }
        }
        .sheet(isPresented: $appState.isPlayerPresented) {
            FullPlayerView(audioEngine: audioEngine)
        }
    }
}

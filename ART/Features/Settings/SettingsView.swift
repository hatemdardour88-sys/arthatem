import SwiftData
import SwiftUI

struct SettingsView: View {
    @Environment(\.artPalette) private var palette
    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.modelContext) private var modelContext

    @ObservedObject var audioEngine: ARTAudioEngine
    @ObservedObject var downloadManager: DownloadManager

    @AppStorage("art.appearance.mode") private var appearanceModeRaw: String = AppearanceMode.system.rawValue
    @AppStorage("art.appicon.choice") private var appIconChoiceRaw: String = AppIconChoice.auto.rawValue
    @AppStorage("art.visualizer.enabled") private var visualizerEnabled: Bool = true
    @AppStorage("art.visualizer.style") private var visualizerStyleRaw: String = VisualizerStyle.retroBars.rawValue
    @AppStorage("art.playback.quality") private var audioQuality: String = "Original / Lossless"

    @State private var showStatsSheet = false
    @State private var showDownloadsSheet = false
    @State private var showLicenseSheet = false
    @State private var showPrivacySheet = false
    @State private var exportedArchiveURL: URL?
    @State private var storage = FileStorageManager.shared.calculateStorageBreakdown()

    private var appearanceMode: AppearanceMode {
        AppearanceMode(rawValue: appearanceModeRaw) ?? .system
    }

    private var effectiveColorScheme: ColorScheme {
        appearanceMode.colorScheme ?? systemColorScheme
    }

    var body: some View {
        NavigationStack {
            ZStack {
                RetroGrainBackground()

                ScrollView {
                    VStack(spacing: 16) {
                        // Appearance & Icons
                        RetroWindowPanel(title: "Appearance & Icons") {
                            VStack(alignment: .leading, spacing: 12) {
                                Text("Theme Mode")
                                    .font(ARTFonts.mono(11, weight: .bold))
                                    .foregroundStyle(palette.secondaryText)

                                Picker("Appearance", selection: $appearanceModeRaw) {
                                    ForEach(AppearanceMode.allCases) { mode in
                                        Text(mode.displayName).tag(mode.rawValue)
                                    }
                                }
                                .pickerStyle(.segmented)

                                Divider()

                                Text("Application Icon")
                                    .font(ARTFonts.mono(11, weight: .bold))
                                    .foregroundStyle(palette.secondaryText)

                                Picker("App Icon", selection: $appIconChoiceRaw) {
                                    ForEach(AppIconChoice.allCases) { choice in
                                        Text(choice.displayName).tag(choice.rawValue)
                                    }
                                }
                                .pickerStyle(.menu)

                                if let iconError = AppIconManager.shared.lastIconError {
                                    Text(iconError)
                                        .font(ARTFonts.mono(10))
                                        .foregroundStyle(palette.warningAmber)
                                }
                            }
                        }

                        // Playback & Visualizer
                        RetroWindowPanel(title: "Playback & Visualizer") {
                            VStack(alignment: .leading, spacing: 12) {
                                Picker("Audio Quality", selection: $audioQuality) {
                                    Text("Original / Lossless").tag("Original / Lossless")
                                    Text("High (320 kbps)").tag("High (320 kbps)")
                                    Text("Data Saver (128 kbps)").tag("Data Saver (128 kbps)")
                                }

                                Toggle("Shuffle by Default", isOn: $audioEngine.isShuffled)
                                    .tint(palette.caramelAccent)

                                Picker("Repeat Mode", selection: $audioEngine.repeatMode) {
                                    ForEach(RepeatMode.allCases, id: \.self) { mode in
                                        Text(mode.rawValue.capitalized).tag(mode)
                                    }
                                }
                                .pickerStyle(.segmented)

                                Divider()

                                Toggle("Enable Real-Time Visualizer", isOn: $visualizerEnabled)
                                    .tint(palette.caramelAccent)

                                Picker("Visualizer Style", selection: $visualizerStyleRaw) {
                                    ForEach(VisualizerStyle.allCases) { style in
                                        Text(style.rawValue).tag(style.rawValue)
                                    }
                                }
                                .pickerStyle(.menu)
                                .disabled(!visualizerEnabled)
                            }
                        }

                        // Downloads & Storage
                        RetroWindowPanel(title: "Downloads & Storage", badge: FileStorageManager.formatByteCount(storage.totalBytes)) {
                            VStack(alignment: .leading, spacing: 10) {
                                Toggle("Wi-Fi Only Downloads", isOn: $downloadManager.wifiOnlyDownloads)
                                    .tint(palette.caramelAccent)

                                HStack(spacing: 10) {
                                    Button("Download Manager") {
                                        showDownloadsSheet = true
                                    }
                                    .buttonStyle(RetroButtonStyle())

                                    Button("Clean Temp Cache") {
                                        FileStorageManager.shared.clearTemporaryCache()
                                        storage = FileStorageManager.shared.calculateStorageBreakdown()
                                    }
                                    .buttonStyle(RetroButtonStyle())
                                }
                            }
                        }

                        // Privacy & Statistics
                        RetroWindowPanel(title: "Privacy & Data Controls") {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("All listening history, playlists, and imported tracks remain strictly local on your device.")
                                    .font(ARTFonts.body(12))
                                    .foregroundStyle(palette.secondaryText)

                                HStack(spacing: 10) {
                                    Button("Listening Stats") {
                                        showStatsSheet = true
                                    }
                                    .buttonStyle(RetroButtonStyle(prominent: true))

                                    Button("Export Portable JSON") {
                                        let repo = LibraryRepository(modelContext: modelContext)
                                        exportedArchiveURL = try? repo.exportPortableArchive()
                                    }
                                    .buttonStyle(RetroButtonStyle())
                                }

                                if let exportedArchiveURL {
                                    ShareLink(item: exportedArchiveURL) {
                                        Label("Share Exported Library JSON", systemImage: "square.and.arrow.up")
                                            .font(ARTFonts.mono(11, weight: .bold))
                                    }
                                }
                            }
                        }

                        // About Application
                        RetroWindowPanel(title: "About A.R.T.", badge: "v1.0.0") {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("A.R.T. — Open-Source Retro Cassette Music Player")
                                    .font(ARTFonts.title(15))
                                    .foregroundStyle(palette.primaryText)
                                Text("Built with native Swift, SwiftUI, AVFoundation, MediaPlayer, and SwiftData. Designed for iOS-first playback with portable cross-platform schemas.")
                                    .font(ARTFonts.body(12))
                                    .foregroundStyle(palette.secondaryText)

                                HStack(spacing: 10) {
                                    Button("MIT License & Credits") { showLicenseSheet = true }
                                        .buttonStyle(RetroButtonStyle())
                                    Button("Privacy Policy") { showPrivacySheet = true }
                                        .buttonStyle(RetroButtonStyle())
                                }
                            }
                        }
                    }
                    .padding()
                    .padding(.bottom, 80)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: appearanceModeRaw) { _, _ in
                syncIcon()
            }
            .onChange(of: appIconChoiceRaw) { _, _ in
                syncIcon()
            }
            .onChange(of: visualizerEnabled) { _, newValue in
                audioEngine.visualizer.isEnabled = newValue
            }
            .onAppear {
                audioEngine.visualizer.isEnabled = visualizerEnabled
                storage = FileStorageManager.shared.calculateStorageBreakdown()
            }
            .sheet(isPresented: $showStatsSheet) {
                ListeningStatsView()
            }
            .sheet(isPresented: $showDownloadsSheet) {
                DownloadsView(downloadManager: downloadManager)
            }
            .sheet(isPresented: $showLicenseSheet) {
                DocumentationSheetView(
                    title: "License & Credits",
                    bodyText: """
                    A.R.T. Open-Source iOS Music Player
                    Copyright (c) 2026 A.R.T. Contributors
                    Licensed under the MIT License.

                    Original Code & Assets:
                    - All Swift source code, cassette illustrations, cover designer templates, and light/dark A.R.T. app icons are original open-source works.

                    Optional Third-Party Packages:
                    - Optional pluggable Swift packages are documented separately under THIRD_PARTY_LICENSES.md and are not bundled into the core unsigned build.
                    """
                )
            }
            .sheet(isPresented: $showPrivacySheet) {
                DocumentationSheetView(
                    title: "Privacy Policy",
                    bodyText: """
                    A.R.T. is designed with local-first privacy:
                    - Zero analytics SDKs, zero tracking, zero user accounts.
                    - Music selected through Files stays in its original folder. A.R.T. stores a bookmark and reads audio in place instead of copying it.
                    - Playlists, metadata, custom cover artwork, downloads, and listening statistics are stored inside A.R.T.'s app container.
                    - Folder permissions can be revoked from iOS privacy settings at any time.
                    """
                )
            }
        }
    }

    private func syncIcon() {
        let choice = AppIconChoice(rawValue: appIconChoiceRaw) ?? .auto
        AppIconManager.shared.applyIcon(choice: choice, effectiveColorScheme: effectiveColorScheme)
    }
}

struct DocumentationSheetView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.artPalette) private var palette
    let title: String
    let bodyText: String

    var body: some View {
        NavigationStack {
            ZStack {
                RetroGrainBackground()
                ScrollView {
                    RetroWindowPanel(title: title) {
                        Text(bodyText)
                            .font(ARTFonts.body(13))
                            .foregroundStyle(palette.primaryText)
                    }
                    .padding()
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

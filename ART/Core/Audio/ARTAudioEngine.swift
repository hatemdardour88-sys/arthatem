import AVFoundation
import Foundation
import MediaPlayer
import SwiftData
import UIKit

@MainActor
final class ARTAudioEngine: ObservableObject {
    @Published private(set) var currentItem: PlaybackItem?
    @Published private(set) var queue: [PlaybackItem] = []
    @Published private(set) var currentIndex: Int = 0
    @Published private(set) var isPlaying: Bool = false
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var isShuffled: Bool = false
    @Published var repeatMode: RepeatMode = .off
    @Published private(set) var sleepTimerRemaining: TimeInterval?
    @Published private(set) var lastError: String?
    @Published private(set) var activePlaylistID: UUID?
    @Published private(set) var activePlaylistTitle: String?

    let visualizer = AudioVisualizerAnalyzer()

    private let audioEngine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private var radioPlayer: AVPlayer?
    private var radioStatusObserver: NSKeyValueObservation?

    private var currentAudioFile: AVAudioFile?
    private var seekFrameOffset: AVAudioFramePosition = 0
    private var playbackGeneration: Int = 0
    private var progressTimer: Timer?
    private var sleepTimer: Timer?
    private var tapInstalled = false

    private var originalQueueBeforeShuffle: [PlaybackItem] = []
    private var sessionListenedSeconds: Double = 0
    private var modelContext: ModelContext?

    init() {
        configureAudioEngineGraph()
        configureAudioSession()
        configureRemoteCommands()
        observeAudioNotifications()
    }

    func attachModelContext(_ context: ModelContext) {
        self.modelContext = context
    }

    // MARK: - Public Transport Controls

    func playTrack(_ track: TrackEntity, in tracks: [TrackEntity]? = nil, playlist: PlaylistEntity? = nil) {
        let sourceTracks = tracks ?? [track]
        let items = sourceTracks.compactMap { makePlaybackItem(from: $0) }
        guard !items.isEmpty else {
            lastError = "Audio file for '\(track.title)' is unavailable on this device."
            return
        }

        activePlaylistID = playlist?.id
        activePlaylistTitle = playlist?.name
        if let playlist {
            playlist.playCount += 1
            playlist.lastPlayedAt = Date()
            try? modelContext?.save()
        }

        let targetIndex = items.firstIndex(where: { $0.id == track.id }) ?? 0
        originalQueueBeforeShuffle = items

        if isShuffled {
            let selected = items[targetIndex]
            var remaining = items
            remaining.remove(at: targetIndex)
            remaining.shuffle()
            queue = [selected] + remaining
            currentIndex = 0
        } else {
            queue = items
            currentIndex = targetIndex
        }

        startPlayback(at: currentIndex)
    }

    func playPlaylist(_ playlist: PlaylistEntity, shuffled: Bool = false) {
        let availableTracks = playlist.orderedTracks.filter { $0.isFileAvailable }
        guard let first = availableTracks.first else {
            lastError = "No playable tracks found in '\(playlist.name)'."
            return
        }
        isShuffled = shuffled
        playTrack(first, in: availableTracks, playlist: playlist)
    }

    func playRadioStation(_ station: RadioStationEntity) {
        guard let url = station.streamURL else {
            lastError = "Invalid stream URL for '\(station.name)'."
            return
        }

        flushListeningEventIfNeeded()
        stopLocalAudioEngine()

        let item = PlaybackItem(
            id: station.id,
            title: station.name,
            artist: station.tagline,
            album: "\(station.genre.rawValue) Radio",
            genre: station.genre.rawValue,
            duration: 0,
            artworkURL: nil,
            kind: .radioStream(url: url, stationID: station.id),
            sourceLabel: "LIVE RADIO"
        )

        queue = [item]
        originalQueueBeforeShuffle = [item]
        currentIndex = 0
        currentItem = item
        duration = 0
        currentTime = 0
        activePlaylistID = nil
        activePlaylistTitle = nil

        station.lastPlayedAt = Date()
        try? modelContext?.save()

        startRadioStream(url: url, item: item)
    }

    func togglePlayPause() {
        guard let item = currentItem else { return }
        if item.isLiveStream {
            if isPlaying {
                radioPlayer?.pause()
                isPlaying = false
            } else {
                try? AVAudioSession.sharedInstance().setActive(true)
                radioPlayer?.play()
                isPlaying = true
            }
            updateNowPlayingInfo()
            return
        }

        if isPlaying {
            pauseLocalPlayback()
        } else {
            resumeLocalPlayback()
        }
    }

    func pause() {
        guard isPlaying else { return }
        if currentItem?.isLiveStream == true {
            radioPlayer?.pause()
            isPlaying = false
            updateNowPlayingInfo()
        } else {
            pauseLocalPlayback()
        }
    }

    func nextTrack() {
        guard !queue.isEmpty else { return }
        if repeatMode == .one {
            seek(to: 0)
            if !isPlaying { resumeLocalPlayback() }
            return
        }

        if currentIndex + 1 < queue.count {
            startPlayback(at: currentIndex + 1)
        } else if repeatMode == .all {
            startPlayback(at: 0)
        } else {
            pause()
            seek(to: 0)
        }
    }

    func previousTrack() {
        guard !queue.isEmpty else { return }
        if currentTime > 3.0 {
            seek(to: 0)
            return
        }
        if currentIndex > 0 {
            startPlayback(at: currentIndex - 1)
        } else if repeatMode == .all {
            startPlayback(at: max(0, queue.count - 1))
        } else {
            seek(to: 0)
        }
    }

    func seek(to seconds: Double) {
        guard let item = currentItem, !item.isLiveStream, let audioFile = currentAudioFile else { return }
        let sampleRate = audioFile.processingFormat.sampleRate
        guard sampleRate > 0 else { return }

        let clampedSeconds = max(0, min(seconds, duration))
        let targetFrame = AVAudioFramePosition(clampedSeconds * sampleRate)
        let totalFrames = audioFile.length
        guard targetFrame < totalFrames else {
            nextTrack()
            return
        }

        let wasPlaying = isPlaying
        playbackGeneration += 1
        let gen = playbackGeneration
        playerNode.stop()

        let remainingFrames = AVAudioFrameCount(totalFrames - targetFrame)
        seekFrameOffset = targetFrame
        currentTime = clampedSeconds

        playerNode.scheduleSegment(
            audioFile,
            startingFrame: targetFrame,
            frameCount: remainingFrames,
            at: nil
        ) { [weak self] in
            Task { @MainActor in
                self?.handleSegmentCompletion(generation: gen)
            }
        }

        if wasPlaying {
            ensureAudioEngineRunning()
            playerNode.play()
            isPlaying = true
        }
        updateNowPlayingInfo()
    }

    func toggleShuffle() {
        isShuffled.toggle()
        guard let current = currentItem, !current.isLiveStream, queue.count > 1 else { return }
        if isShuffled {
            var remaining = queue.filter { $0.id != current.id }
            remaining.shuffle()
            queue = [current] + remaining
            currentIndex = 0
        } else if !originalQueueBeforeShuffle.isEmpty {
            queue = originalQueueBeforeShuffle
            currentIndex = queue.firstIndex(where: { $0.id == current.id }) ?? 0
        }
    }

    func cycleRepeatMode() {
        repeatMode = repeatMode.next
    }

    func enqueueNext(_ track: TrackEntity) {
        guard let item = makePlaybackItem(from: track) else {
            lastError = "File for '\(track.title)' is unavailable."
            return
        }
        if queue.isEmpty {
            playTrack(track)
            return
        }
        let insertIndex = min(queue.count, currentIndex + 1)
        queue.insert(item, at: insertIndex)
        originalQueueBeforeShuffle.append(item)
    }

    func appendToQueue(_ track: TrackEntity) {
        guard let item = makePlaybackItem(from: track) else {
            lastError = "File for '\(track.title)' is unavailable."
            return
        }
        if queue.isEmpty {
            playTrack(track)
            return
        }
        queue.append(item)
        originalQueueBeforeShuffle.append(item)
    }

    func jumpToQueueIndex(_ index: Int) {
        guard queue.indices.contains(index) else { return }
        startPlayback(at: index)
    }

    func removeQueueItem(at offsets: IndexSet) {
        let removingCurrent = offsets.contains(currentIndex)
        queue.remove(atOffsets: offsets)
        if queue.isEmpty {
            stopAll()
            return
        }
        if removingCurrent {
            let nextIdx = min(currentIndex, queue.count - 1)
            startPlayback(at: nextIdx)
        } else if let current = currentItem, let newIdx = queue.firstIndex(where: { $0.id == current.id }) {
            currentIndex = newIdx
        }
    }

    func moveQueueItems(from source: IndexSet, to destination: Int) {
        let currentID = currentItem?.id
        queue.move(fromOffsets: source, toOffset: destination)
        if let currentID, let newIdx = queue.firstIndex(where: { $0.id == currentID }) {
            currentIndex = newIdx
        }
    }

    // MARK: - Sleep Timer

    func setSleepTimer(minutes: Int?) {
        sleepTimer?.invalidate()
        sleepTimer = nil

        guard let minutes, minutes > 0 else {
            sleepTimerRemaining = nil
            return
        }

        sleepTimerRemaining = TimeInterval(minutes * 60)
        sleepTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                guard let remaining = self.sleepTimerRemaining else { return }
                if remaining <= 1 {
                    self.sleepTimer?.invalidate()
                    self.sleepTimer = nil
                    self.sleepTimerRemaining = nil
                    self.pause()
                } else {
                    self.sleepTimerRemaining = remaining - 1
                }
            }
        }
    }

    func stopAll() {
        flushListeningEventIfNeeded()
        stopLocalAudioEngine()
        stopRadioStream()
        currentItem = nil
        queue = []
        currentIndex = 0
        currentTime = 0
        duration = 0
        isPlaying = false
        visualizer.reset()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Internal Local Engine Setup

    private func configureAudioEngineGraph() {
        audioEngine.attach(playerNode)
        audioEngine.connect(playerNode, to: audioEngine.mainMixerNode, format: nil)
        installVisualizerTapIfNeeded()
    }

    private func installVisualizerTapIfNeeded() {
        guard !tapInstalled else { return }
        let format = audioEngine.mainMixerNode.outputFormat(forBus: 0)
        audioEngine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            self?.visualizer.processBuffer(buffer)
        }
        tapInstalled = true
    }

    private func configureAudioSession() {
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback, mode: .default, options: [.allowAirPlay, .allowBluetoothA2DP])
            try session.setActive(true)
        } catch {
            lastError = "Audio session configuration failed: \(error.localizedDescription)"
        }
    }

    private func ensureAudioEngineRunning() {
        do {
            try AVAudioSession.sharedInstance().setActive(true)
            if !audioEngine.isRunning {
                try audioEngine.start()
            }
        } catch {
            lastError = "Unable to start audio engine: \(error.localizedDescription)"
        }
    }

    private func startPlayback(at index: Int) {
        guard queue.indices.contains(index) else { return }
        flushListeningEventIfNeeded()
        stopRadioStream()

        currentIndex = index
        let item = queue[index]
        currentItem = item

        switch item.kind {
        case .localFile(let url, let trackID):
            startLocalFile(url: url, trackID: trackID, item: item)
        case .radioStream(let url, _):
            startRadioStream(url: url, item: item)
        }
    }

    private func startLocalFile(url: URL, trackID: UUID, item: PlaybackItem) {
        guard FileManager.default.fileExists(atPath: url.path) else {
            lastError = "Missing audio file for '\(item.title)'."
            isPlaying = false
            return
        }

        do {
            playbackGeneration += 1
            let gen = playbackGeneration
            playerNode.stop()

            // Open the selected source inside a coordinated read. This matters for
            // folders supplied by iCloud Drive or another Files File Provider.
            let coordinator = NSFileCoordinator(filePresenter: nil)
            var coordinationError: NSError?
            var openError: Error?
            var openedFile: AVAudioFile?
            coordinator.coordinate(
                readingItemAt: url,
                options: [.withoutChanges],
                error: &coordinationError
            ) { coordinatedURL in
                do {
                    openedFile = try AVAudioFile(forReading: coordinatedURL)
                } catch {
                    openError = error
                }
            }

            if let coordinationError { throw coordinationError }
            if let openError { throw openError }
            guard let file = openedFile else {
                throw NSError(
                    domain: "ARTPlayback",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "A.R.T. could not open the selected audio file."]
                )
            }
            currentAudioFile = file

            let sampleRate = file.processingFormat.sampleRate
            let totalDuration = sampleRate > 0 ? Double(file.length) / sampleRate : item.duration
            duration = totalDuration
            currentTime = 0
            seekFrameOffset = 0
            lastError = nil

            playerNode.scheduleFile(file, at: nil) { [weak self] in
                Task { @MainActor in
                    self?.handleSegmentCompletion(generation: gen)
                }
            }

            ensureAudioEngineRunning()
            playerNode.play()
            isPlaying = true
            startProgressTimer()
            markTrackPlayed(trackID: trackID)
            updateNowPlayingInfo()
        } catch {
            lastError = "Could not open '\(item.title)': \(error.localizedDescription)"
            isPlaying = false
        }
    }

    private func pauseLocalPlayback() {
        playerNode.pause()
        isPlaying = false
        visualizer.reset()
        updateNowPlayingInfo()
    }

    private func resumeLocalPlayback() {
        guard currentAudioFile != nil else {
            if queue.indices.contains(currentIndex) {
                startPlayback(at: currentIndex)
            }
            return
        }
        ensureAudioEngineRunning()
        playerNode.play()
        isPlaying = true
        startProgressTimer()
        updateNowPlayingInfo()
    }

    private func stopLocalAudioEngine() {
        playbackGeneration += 1
        playerNode.stop()
        currentAudioFile = nil
        progressTimer?.invalidate()
        progressTimer = nil
    }

    private func startRadioStream(url: URL, item: PlaybackItem) {
        stopLocalAudioEngine()
        stopRadioStream()

        do {
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            lastError = error.localizedDescription
        }

        let playerItem = AVPlayerItem(url: url)
        let player = AVPlayer(playerItem: playerItem)
        player.automaticallyWaitsToMinimizeStalling = true
        self.radioPlayer = player

        radioStatusObserver = playerItem.observe(\.status, options: [.new]) { [weak self] observed, _ in
            Task { @MainActor in
                if observed.status == .failed {
                    self?.lastError = observed.error?.localizedDescription ?? "Radio stream failed to connect."
                    self?.isPlaying = false
                }
            }
        }

        player.play()
        isPlaying = true
        lastError = nil
        updateNowPlayingInfo()
    }

    private func stopRadioStream() {
        radioStatusObserver?.invalidate()
        radioStatusObserver = nil
        radioPlayer?.pause()
        radioPlayer = nil
    }

    private func handleSegmentCompletion(generation: Int) {
        guard generation == playbackGeneration else { return }
        flushListeningEventIfNeeded()
        if repeatMode == .one {
            seek(to: 0)
            ensureAudioEngineRunning()
            playerNode.play()
            isPlaying = true
        } else {
            nextTrack()
        }
    }

    private func startProgressTimer() {
        progressTimer?.invalidate()
        progressTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshPlaybackProgress()
            }
        }
    }

    private func refreshPlaybackProgress() {
        guard isPlaying,
              let item = currentItem,
              !item.isLiveStream,
              let audioFile = currentAudioFile,
              let nodeTime = playerNode.lastRenderTime,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime) else {
            return
        }

        let sampleRate = audioFile.processingFormat.sampleRate
        guard sampleRate > 0 else { return }
        let elapsedFrames = seekFrameOffset + playerTime.sampleTime
        let seconds = max(0, min(duration, Double(elapsedFrames) / sampleRate))
        currentTime = seconds
        sessionListenedSeconds += 0.25
    }

    // MARK: - Persistence & Statistics

    private func makePlaybackItem(from track: TrackEntity) -> PlaybackItem? {
        // Resolve only the URL while building a queue. Do not stat every file on the
        // main actor; existence and open errors are checked when a track is actually played.
        guard let url = track.fileURL else {
            return nil
        }
        return PlaybackItem(
            id: track.id,
            title: track.title,
            artist: track.artist,
            album: track.album,
            genre: track.genre,
            duration: track.duration,
            artworkURL: track.artworkURL,
            kind: .localFile(url: url, trackID: track.id),
            sourceLabel: track.sourceKind.displayLabel
        )
    }

    private func markTrackPlayed(trackID: UUID) {
        guard let context = modelContext else { return }
        let desc = FetchDescriptor<TrackEntity>(predicate: #Predicate { $0.id == trackID })
        if let track = try? context.fetch(desc).first {
            track.playCount += 1
            track.lastPlayedAt = Date()
            try? context.save()
        }
    }

    private func flushListeningEventIfNeeded() {
        guard sessionListenedSeconds >= 3.0, let item = currentItem, let context = modelContext else {
            sessionListenedSeconds = 0
            return
        }

        let event = ListeningEventEntity(
            trackID: item.id,
            trackTitle: item.title,
            artist: item.artist,
            album: item.album,
            genre: item.genre,
            playlistID: activePlaylistID,
            playlistTitle: activePlaylistTitle,
            durationListened: sessionListenedSeconds
        )
        context.insert(event)
        try? context.save()
        sessionListenedSeconds = 0
    }

    // MARK: - Remote Command Center & Lock Screen

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if !self.isPlaying { self.togglePlayPause() }
            }
            return .success
        }

        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.pause()
            }
            return .success
        }

        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.togglePlayPause()
            }
            return .success
        }

        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.nextTrack()
            }
            return .success
        }

        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                self?.previousTrack()
            }
            return .success
        }

        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let posEvent = event as? MPChangePlaybackPositionCommandEvent else {
                return .commandFailed
            }
            Task { @MainActor in
                self?.seek(to: posEvent.positionTime)
            }
            return .success
        }
    }

    private func updateNowPlayingInfo() {
        guard let item = currentItem else {
            MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            return
        }

        var info: [String: Any] = [
            MPMediaItemPropertyTitle: item.title,
            MPMediaItemPropertyArtist: item.artist,
            MPMediaItemPropertyAlbumTitle: item.album,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyIsLiveStream: item.isLiveStream
        ]

        if !item.isLiveStream {
            info[MPMediaItemPropertyPlaybackDuration] = duration
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = currentTime
        }

        if let artworkURL = item.artworkURL,
           let data = try? Data(contentsOf: artworkURL),
           let image = UIImage(data: data) {
            let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
            info[MPMediaItemPropertyArtwork] = artwork
        }

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    // MARK: - Audio Interruptions & Route Changes

    private func observeAudioNotifications() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let userInfo = notification.userInfo,
                  let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: typeValue) else { return }

            let optionsValue = userInfo[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsValue)

            Task { @MainActor in
                guard let self else { return }
                switch type {
                case .began:
                    if self.isPlaying {
                        self.pause()
                    }
                case .ended:
                    if options.contains(.shouldResume) {
                        self.togglePlayPause()
                    }
                @unknown default:
                    break
                }
            }
        }

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let userInfo = notification.userInfo,
                  let reasonValue = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue) else { return }

            if reason == .oldDeviceUnavailable {
                Task { @MainActor in
                    self?.pause()
                }
            }
        }
    }
}

import AVFoundation
import Foundation

enum VisualizerStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case retroBars = "Retro Bars"
    case oscilloscope = "Oscilloscope"
    case spectrum = "Spectrum"
    case cassetteScope = "Cassette Scope"

    var id: String { rawValue }
}

/// Copies a small sample off the audio render callback, then performs spectrum analysis
/// on a utility task. UI updates are throttled to keep visualization from competing with playback.
@MainActor
final class AudioVisualizerAnalyzer: ObservableObject {
    @Published private(set) var spectrumBands: [Float] = Array(repeating: 0, count: 24)
    @Published private(set) var waveformSamples: [Float] = Array(repeating: 0, count: 64)
    @Published private(set) var rmsLevel: Float = 0

    nonisolated(unsafe) private let callbackLock = NSLock()
    nonisolated(unsafe) private var lastCallbackNanos: UInt64 = 0
    nonisolated(unsafe) private var audioCallbackEnabled = true

    var isEnabled: Bool = true {
        didSet {
            callbackLock.lock()
            audioCallbackEnabled = isEnabled
            callbackLock.unlock()
            if !isEnabled {
                reset()
            }
        }
    }

    func reset() {
        spectrumBands = Array(repeating: 0, count: 24)
        waveformSamples = Array(repeating: 0, count: 64)
        rmsLevel = 0
    }

    nonisolated func processBuffer(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData else { return }

        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return }

        // 70 ms limits work and UI publication to approximately 14 frames per second.
        let now = DispatchTime.now().uptimeNanoseconds
        callbackLock.lock()
        let enabled = audioCallbackEnabled
        let shouldProcess = enabled && (lastCallbackNanos == 0 || now &- lastCallbackNanos >= 70_000_000)
        if shouldProcess {
            lastCallbackNanos = now
        }
        callbackLock.unlock()
        guard shouldProcess else { return }

        let sampleRate = buffer.format.sampleRate > 0 ? buffer.format.sampleRate : 44_100
        let channelCount = Int(buffer.format.channelCount)
        let sampleCount = min(frameLength, 256)
        let strideStep = max(1, frameLength / sampleCount)

        // Copy samples while the render buffer is valid; never pass its raw pointers to another task.
        var mono = [Float](repeating: 0, count: sampleCount)
        var waveform = [Float](repeating: 0, count: 64)
        var sumSquares: Float = 0

        for index in 0..<sampleCount {
            let sourceIndex = min(frameLength - 1, index * strideStep)
            var mixed: Float = 0
            for channel in 0..<channelCount {
                mixed += channelData[channel][sourceIndex]
            }
            mixed /= Float(max(1, channelCount))
            mono[index] = mixed
            sumSquares += mixed * mixed
        }

        let waveformStep = max(1, frameLength / 64)
        for index in 0..<64 {
            let sourceIndex = min(frameLength - 1, index * waveformStep)
            waveform[index] = max(-1, min(1, channelData[0][sourceIndex]))
        }

        let rms = sqrt(sumSquares / Float(sampleCount))
        let effectiveRate = sampleRate / Double(strideStep)

        Task.detached(priority: .utility) { [weak self] in
            let bands = Self.calculateBands(samples: mono, effectiveRate: effectiveRate)
            await self?.publish(bands: bands, waveform: waveform, rms: rms)
        }
    }

    nonisolated private static func calculateBands(samples: [Float], effectiveRate: Double) -> [Float] {
        let frequencies: [Double] = [
            45, 65, 90, 125, 175, 240, 320, 420,
            550, 720, 950, 1250, 1650, 2150, 2800, 3600,
            4600, 5800, 7200, 8800, 10600, 12600, 14800, 17200
        ]

        let sampleCount = samples.count
        guard sampleCount > 1, effectiveRate > 0 else {
            return Array(repeating: 0, count: 24)
        }

        var windowed = [Float](repeating: 0, count: sampleCount)
        for index in 0..<sampleCount {
            let window = Float(0.5 * (1.0 - cos(2.0 * Double.pi * Double(index) / Double(sampleCount - 1))))
            windowed[index] = samples[index] * window
        }

        var bands = [Float](repeating: 0, count: frequencies.count)
        let count = Float(sampleCount)

        for (bandIndex, frequency) in frequencies.enumerated() {
            guard frequency < effectiveRate * 0.48 else { continue }

            let omega = (2.0 * Double.pi * frequency) / effectiveRate
            let coefficient = Float(2.0 * cos(omega))
            var q1: Float = 0
            var q2: Float = 0

            for sample in windowed {
                let q0 = coefficient * q1 - q2 + sample
                q2 = q1
                q1 = q0
            }

            let power = max(0, q1 * q1 + q2 * q2 - q1 * q2 * coefficient)
            let magnitude = sqrt(power) / (count * 0.25)
            bands[bandIndex] = min(1, max(0, log10(1 + magnitude * 18) / 1.25))
        }
        return bands
    }

    private func publish(bands: [Float], waveform: [Float], rms: Float) {
        guard isEnabled else { return }

        var smoothedBands = spectrumBands
        for index in 0..<min(24, bands.count) {
            let target = bands[index]
            let previous = smoothedBands[index]
            smoothedBands[index] = target > previous
                ? (previous * 0.25 + target * 0.75)
                : (previous * 0.72 + target * 0.28)
        }

        spectrumBands = smoothedBands
        waveformSamples = waveform
        rmsLevel = min(1, rms * 2.2)
    }
}

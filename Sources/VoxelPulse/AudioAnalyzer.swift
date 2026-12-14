import Accelerate
import Foundation
import QuartzCore

/// A snapshot of the music features the shaders react to. All values are 0…1.
struct AudioFeatures {
    var spectrum = [Float](repeating: 0, count: AudioAnalyzer.bandCount)
    var bass: Float = 0
    var mid: Float = 0
    var treble: Float = 0
    var level: Float = 0
    var beatCount: Int = 0
}

/// Turns a stream of mono samples into a 32-band log-spaced spectrum,
/// bass/mid/treble energy and beat onsets. Thread-safe: feed it from an
/// audio thread, read it from the render thread.
final class AudioAnalyzer {
    static let bandCount = 32

    private let n = 2048
    private let log2n: vDSP_Length = 11
    private let hop = 1024

    private var ring: [Float]
    private var writeIndex = 0
    private var newSamples = 0

    private var window: [Float]
    private var frame: [Float]
    private var real: [Float]
    private var imag: [Float]
    private var power: [Float]
    private let fftSetup: FFTSetup

    private var sampleRate: Double = 48_000
    private var bandBins: [(Int, Int)] = []

    private var smoothed = [Float](repeating: 0, count: AudioAnalyzer.bandCount)
    private var agcPeak: Float = 0.5
    private var bassHistory = [Float](repeating: 0, count: 43)
    private var historyIndex = 0
    private var lastBeat: CFTimeInterval = 0

    private let lock = NSLock()
    private var output = AudioFeatures()
    private var lastInputTime: CFTimeInterval = 0

    /// User-controlled gain.
    var sensitivity: Float = 1.0

    init() {
        ring = [Float](repeating: 0, count: n)
        window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        frame = [Float](repeating: 0, count: n)
        real = [Float](repeating: 0, count: n / 2)
        imag = [Float](repeating: 0, count: n / 2)
        power = [Float](repeating: 0, count: n / 2)
        fftSetup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        computeBands()
    }

    deinit { vDSP_destroy_fftsetup(fftSetup) }

    func setSampleRate(_ rate: Double) {
        lock.lock(); defer { lock.unlock() }
        guard rate > 0, rate != sampleRate else { return }
        sampleRate = rate
        computeBands()
    }

    /// Clears the output so the visuals fall back to their idle animation.
    func reset() {
        lock.lock(); defer { lock.unlock() }
        output = AudioFeatures()
        smoothed = [Float](repeating: 0, count: Self.bandCount)
        lastInputTime = 0
    }

    /// Seconds since audio was last received (∞ if never).
    var secondsSinceInput: CFTimeInterval {
        lock.lock(); defer { lock.unlock() }
        return lastInputTime == 0 ? .infinity : CACurrentMediaTime() - lastInputTime
    }

    func snapshot() -> AudioFeatures {
        lock.lock(); defer { lock.unlock() }
        return output
    }

    private func computeBands() {
        let lo = 30.0
        let hi = min(16_000.0, sampleRate / 2 - 1)
        let binHz = sampleRate / Double(n)
        bandBins = (0..<Self.bandCount).map { i in
            let f0 = lo * pow(hi / lo, Double(i) / Double(Self.bandCount))
            let f1 = lo * pow(hi / lo, Double(i + 1) / Double(Self.bandCount))
            let b0 = max(1, Int(f0 / binHz))
            let b1 = min(n / 2 - 1, max(b0 + 1, Int(f1 / binHz)))
            return (b0, b1)
        }
    }

    /// Append mono samples. Called on the audio capture thread.
    func append(_ samples: UnsafeBufferPointer<Float>) {
        lock.lock(); defer { lock.unlock() }
        lastInputTime = CACurrentMediaTime()
        for s in samples {
            ring[writeIndex] = s
            writeIndex = (writeIndex + 1) & (n - 1)
            newSamples += 1
            if newSamples >= hop {
                newSamples = 0
                analyze()
            }
        }
    }

    // Must be called with the lock held.
    private func analyze() {
        for i in 0..<n {
            frame[i] = ring[(writeIndex + i) & (n - 1)] * window[i]
        }

        real.withUnsafeMutableBufferPointer { rp in
            imag.withUnsafeMutableBufferPointer { ip in
                var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                frame.withUnsafeBufferPointer { fp in
                    fp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) { cp in
                        vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(n / 2))
                    }
                }
                vDSP_fft_zrip(fftSetup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(n / 2))
            }
        }

        // Band energies in a perceptual (dB) scale.
        var raw = [Float](repeating: 0, count: Self.bandCount)
        let norm = Float(n) // zrip output is scaled by 2, hann halves amplitude → ~n/2·2/2
        for (i, (b0, b1)) in bandBins.enumerated() {
            var sum: Float = 0
            for b in b0..<b1 { sum += power[b] }
            let amp = sqrtf(sum / Float(b1 - b0)) / norm
            let db = 20 * log10f(amp + 1e-9)
            // Gentle tilt so the treble isn't always dimmer than the bass.
            let tilt = Float(i) / Float(Self.bandCount) * 9
            raw[i] = max(0, min(1.5, (db + 72 + tilt) / 60)) * sensitivity
        }

        // Slow automatic gain control so quiet and loud tracks both look lively.
        let frameMax = raw.max() ?? 0
        agcPeak = max(0.35, max(frameMax, agcPeak * 0.997))
        for i in 0..<Self.bandCount {
            let v = min(1, raw[i] / agcPeak)
            let s = smoothed[i]
            smoothed[i] = v > s ? s + (v - s) * 0.65 : s + (v - s) * 0.18
        }

        func avg(_ r: Range<Int>) -> Float {
            smoothed[r].reduce(0, +) / Float(r.count)
        }

        // Beat detection on instantaneous bass energy against the last second.
        let bassNow = raw[0..<8].reduce(0, +) / 8 / agcPeak
        let histAvg = bassHistory.reduce(0, +) / Float(bassHistory.count)
        bassHistory[historyIndex] = bassNow
        historyIndex = (historyIndex + 1) % bassHistory.count
        let now = CACurrentMediaTime()
        var beats = output.beatCount
        if bassNow > histAvg * 1.3, bassNow > 0.3, now - lastBeat > 0.22 {
            lastBeat = now
            beats &+= 1
        }

        output = AudioFeatures(
            spectrum: smoothed,
            bass: avg(0..<8),
            mid: avg(8..<21),
            treble: avg(21..<32),
            level: avg(0..<32),
            beatCount: beats
        )
    }
}

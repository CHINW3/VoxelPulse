import AVFoundation
import CoreAudio
import Foundation

struct CaptureError: LocalizedError {
    let message: String
    var errorDescription: String? { message }

    init(_ message: String, _ status: OSStatus? = nil) {
        self.message = status.map { "\(message) (OSStatus \($0))" } ?? message
    }
}

protocol AudioCapture: AnyObject {
    func start() throws
    func stop()
}

// MARK: - Helpers

private func getProperty<T>(_ object: AudioObjectID,
                            _ selector: AudioObjectPropertySelector,
                            _ initial: T) throws -> T {
    var address = AudioObjectPropertyAddress(mSelector: selector,
                                             mScope: kAudioObjectPropertyScopeGlobal,
                                             mElement: kAudioObjectPropertyElementMain)
    var value = initial
    var size = UInt32(MemoryLayout<T>.size)
    let err = withUnsafeMutablePointer(to: &value) {
        AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
    }
    guard err == noErr else { throw CaptureError("Couldn't read audio property \(selector)", err) }
    return value
}

/// Mix an AudioBufferList (interleaved or not) down to mono into `out`.
/// Returns the number of frames written.
private func mixToMono(_ list: UnsafeMutableAudioBufferListPointer, into out: inout [Float]) -> Int {
    guard let first = list.first, first.mDataByteSize > 0 else { return 0 }
    let firstChannels = max(1, Int(first.mNumberChannels))
    let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size / firstChannels
    if out.count < frames { out = [Float](repeating: 0, count: frames) }
    for i in 0..<frames { out[i] = 0 }

    var totalChannels = 0
    for buffer in list {
        guard let data = buffer.mData else { continue }
        let ch = max(1, Int(buffer.mNumberChannels))
        let samples = data.assumingMemoryBound(to: Float.self)
        let bufFrames = min(frames, Int(buffer.mDataByteSize) / MemoryLayout<Float>.size / ch)
        for f in 0..<bufFrames {
            var s: Float = 0
            for c in 0..<ch { s += samples[f * ch + c] }
            out[f] += s
        }
        totalChannels += ch
    }
    if totalChannels > 1 {
        let scale = 1 / Float(totalChannels)
        for i in 0..<frames { out[i] *= scale }
    }
    return frames
}

// MARK: - System audio (Core Audio process tap, macOS 14.2+)

/// Captures everything the Mac is playing via a global process tap. The first
/// start triggers the "System Audio Recording" permission prompt.
final class SystemAudioCapture: AudioCapture {
    private let analyzer: AudioAnalyzer
    private let queue = DispatchQueue(label: "app.voxelpulse.systemtap", qos: .userInteractive)

    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var mono = [Float](repeating: 0, count: 4096)
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?

    init(analyzer: AudioAnalyzer) {
        self.analyzer = analyzer
    }

    deinit {
        removeListener()
        stop()
    }

    func start() throws {
        stop()

        // 1. A private, unmuted stereo tap of every process on the system.
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        var err = AudioHardwareCreateProcessTap(description, &tap)
        guard err == noErr else { throw CaptureError("Couldn't create the system audio tap", err) }
        tapID = tap

        let format = try getProperty(tapID, kAudioTapPropertyFormat, AudioStreamBasicDescription())
        analyzer.setSampleRate(format.mSampleRate)

        // 2. Wrap the tap in a private aggregate device clocked by the current output.
        let outputID = try getProperty(AudioObjectID(kAudioObjectSystemObject),
                                       kAudioHardwarePropertyDefaultSystemOutputDevice,
                                       AudioDeviceID(kAudioObjectUnknown))
        let outputUID = try getProperty(outputID, kAudioDevicePropertyDeviceUID, "" as CFString) as String

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "VoxelPulse Listener",
            kAudioAggregateDeviceUIDKey: "app.voxelpulse.aggregate.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: outputUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: description.uuid.uuidString,
            ]],
        ]
        var agg = AudioObjectID(kAudioObjectUnknown)
        err = AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &agg)
        guard err == noErr else { stop(); throw CaptureError("Couldn't create the aggregate device", err) }
        aggregateID = agg

        // 3. Pull the tapped audio into the analyzer.
        var proc: AudioDeviceIOProcID?
        err = AudioDeviceCreateIOProcIDWithBlock(&proc, aggregateID, queue) { [weak self] _, input, _, _, _ in
            guard let self else { return }
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
            let frames = mixToMono(list, into: &self.mono)
            guard frames > 0 else { return }
            self.mono.withUnsafeBufferPointer {
                self.analyzer.append(UnsafeBufferPointer(rebasing: $0[0..<frames]))
            }
        }
        guard err == noErr, let proc else { stop(); throw CaptureError("Couldn't attach to the audio tap", err) }
        procID = proc

        err = AudioDeviceStart(aggregateID, proc)
        guard err == noErr else {
            stop()
            throw CaptureError("Couldn't start listening. Allow VoxelPulse under System Settings › Privacy & Security › Screen & System Audio Recording", err)
        }

        watchDefaultOutput()
    }

    /// Re-create the tap when the user switches speakers/headphones.
    private func watchDefaultOutput() {
        guard defaultDeviceListener == nil else { return }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                guard let self, self.procID != nil else { return }
                try? self.start()
            }
        }
        defaultDeviceListener = listener
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let procID {
                AudioDeviceStop(aggregateID, procID)
                AudioDeviceDestroyIOProcID(aggregateID, procID)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        procID = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    func removeListener() {
        guard let listener = defaultDeviceListener else { return }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultSystemOutputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
        defaultDeviceListener = nil
    }
}

// MARK: - Microphone

final class MicrophoneCapture: AudioCapture {
    private let analyzer: AudioAnalyzer
    private let engine = AVAudioEngine()
    private var mono = [Float](repeating: 0, count: 4096)

    init(analyzer: AudioAnalyzer) {
        self.analyzer = analyzer
    }

    func start() throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .denied, .restricted:
            throw CaptureError("Microphone access is off. Enable it in System Settings › Privacy & Security › Microphone")
        default: break
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw CaptureError("No microphone found") }
        analyzer.setSampleRate(format.sampleRate)

        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self, let data = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            let channels = Int(buffer.format.channelCount)
            if self.mono.count < frames { self.mono = [Float](repeating: 0, count: frames) }
            for f in 0..<frames {
                var s: Float = 0
                for c in 0..<channels { s += data[c][f] }
                self.mono[f] = s / Float(channels)
            }
            self.mono.withUnsafeBufferPointer {
                self.analyzer.append(UnsafeBufferPointer(rebasing: $0[0..<frames]))
            }
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

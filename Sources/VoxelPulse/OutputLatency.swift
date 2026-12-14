import CoreAudio
import Foundation

/// How far behind the playback position the sound actually reaches your ears
/// on the current output (speakers, AirPods…). Apple Music reports where the
/// song *is*, not what you *hear*; on Bluetooth that's ~0.2–0.3 s apart.
enum OutputLatency {
    static func current() -> Double {
        guard let dev = defaultOutputDevice() else { return 0 }
        let rate = nominalRate(dev)
        guard rate > 0 else { return 0 }
        var frames = Double(uint32(dev, kAudioDevicePropertyLatency))
        frames += Double(uint32(dev, kAudioDevicePropertySafetyOffset))
        frames += Double(uint32(dev, kAudioDevicePropertyBufferFrameSize))
        if let stream = firstOutputStream(dev) {
            frames += Double(uint32(stream, kAudioStreamPropertyLatency))
        }
        var seconds = frames / rate
        let transport = uint32(dev, kAudioDevicePropertyTransportType)
        if transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE {
            // Bluetooth devices under-report: the radio link adds ~150 ms more.
            seconds += 0.15
        } else if transport == kAudioDeviceTransportTypeAirPlay {
            seconds = max(seconds, 1.8)
        }
        return min(max(seconds, 0), 3)
    }

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector,
                                   mScope: kAudioObjectPropertyScopeOutput,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private static func defaultOutputDevice() -> AudioObjectID? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var dev = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let err = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev)
        return err == noErr && dev != kAudioObjectUnknown ? dev : nil
    }

    private static func uint32(_ obj: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32 {
        var addr = address(selector)
        if !AudioObjectHasProperty(obj, &addr) { addr.mScope = kAudioObjectPropertyScopeGlobal }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &value) == noErr ? value : 0
    }

    private static func nominalRate(_ dev: AudioObjectID) -> Double {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var rate: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &rate) == noErr ? rate : 0
    }

    private static func firstOutputStream(_ dev: AudioObjectID) -> AudioObjectID? {
        var addr = address(kAudioDevicePropertyStreams)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(dev, &addr, 0, nil, &size) == noErr, size > 0 else { return nil }
        var streams = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &streams) == noErr else { return nil }
        return streams.first
    }
}

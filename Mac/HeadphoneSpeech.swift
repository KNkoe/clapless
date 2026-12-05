import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

/// Only a positively identified, currently selected headphone output is accepted.
/// No direct synthesizer playback and no system-default fallback.
struct HeadphoneRoute: Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String

    private static func read<T>(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
                                initial: T) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        let result = withUnsafeMutableBytes(of: &value) { bytes in
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, bytes.baseAddress!)
        }
        return result == noErr ? value : nil
    }

    private static func string(_ device: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
        read(device, selector, initial: Optional<Unmanaged<CFString>>.none)?
            .map { $0.takeRetainedValue() as String }
    }

    static func current() -> HeadphoneRoute? {
        guard let id = read(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice,
                            initial: AudioDeviceID(0)), id != 0,
              read(id, kAudioDevicePropertyDeviceIsAlive, initial: UInt32(0)) == 1,
              let uid = string(id, kAudioDevicePropertyDeviceUID),
              let name = string(id, kAudioObjectPropertyName),
              let transport = read(id, kAudioDevicePropertyTransportType, initial: UInt32(0)) else { return nil }
        let lower = name.lowercased()
        let headphoneName = AudioPromptScript.isHeadphoneName(lower)
        let source = read(id, kAudioDevicePropertyDataSource, scope: kAudioDevicePropertyScopeOutput, initial: UInt32(0))
        // 'hdpn' is the standard CoreAudio headphone data-source identifier. A built-in speaker
        // or an aggregate/virtual/unknown device is never accepted, even if its name is similar.
        let headphones: UInt32 = 0x6864706e
        let speaker: UInt32 = 0x73706b72
        let external = [kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE,
                        kAudioDeviceTransportTypeUSB].contains(transport)
        let wired = transport == kAudioDeviceTransportTypeBuiltIn && (source == headphones || (headphoneName && source != speaker))
        guard (external && (headphoneName || source == headphones)) || wired else { return nil }
        return HeadphoneRoute(id: id, uid: uid, name: name)
    }
}

/// Render a single utterance to PCM, then use an output AudioQueue explicitly bound to the
/// headphone device UID. Unlike speak(), this never sends speech to the default output.
@MainActor
final class HeadphoneSpeech {
    private var synthesizer: AVSpeechSynthesizer?
    private var queue: AudioQueueRef?
    private var generation = UUID()
    private var route: HeadphoneRoute?
    private var completion: ((Bool) -> Void)?
    private var watchdog: Task<Void, Never>?
    private var seconds = 0.0

    func stop() {
        generation = UUID()
        watchdog?.cancel()
        watchdog = nil
        synthesizer?.stopSpeaking(at: .immediate)
        synthesizer = nil
        if let queue {
            AudioQueueStop(queue, true)
            AudioQueueDispose(queue, true)
        }
        queue = nil
        route = nil
        completion = nil
        seconds = 0
    }

    func speak(_ text: String, voice: String, speed: Double, on route: HeadphoneRoute,
               finished: @escaping (Bool) -> Void) {
        stop()
        let token = generation
        self.route = route
        completion = finished
        guard HeadphoneRoute.current() == route else { return finish(false) }
        let synth = AVSpeechSynthesizer()
        synthesizer = synth
        let utterance = AVSpeechUtterance(string: text)
        if !voice.isEmpty { utterance.voice = AVSpeechSynthesisVoice(identifier: voice) }
        utterance.rate = min(AVSpeechUtteranceMaximumSpeechRate, max(AVSpeechUtteranceMinimumSpeechRate,
                              AVSpeechUtteranceDefaultSpeechRate * Float(speed)))
        // Copy callback-owned PCM into Data before returning to the synthesizer.
        synth.write(utterance) { [weak self] buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else {
                DispatchQueue.main.async { if self?.generation == token { self?.finish(false) } }
                return
            }
            let last = pcm.frameLength == 0
            var format = pcm.format.streamDescription.pointee
            let list = UnsafeMutableAudioBufferListPointer(pcm.mutableAudioBufferList)
            // Native TTS produces a mono PCM stream. Fail closed if a voice uses a different layout.
            let valid = list.count == 1 && format.mChannelsPerFrame == 1 && format.mFormatID == kAudioFormatLinearPCM
            format.mFormatFlags &= ~kAudioFormatFlagIsNonInterleaved
            let data = valid && !last ? list.first.flatMap { audio in
                audio.mData.map { Data(bytes: $0, count: Int(audio.mDataByteSize)) }
            } : nil
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                if last { self.drain() }
                else if let data, valid { self.enqueue(data, format: format, token: token) }
                else { self.finish(false) }
            }
        }
        watchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled, self?.generation == token else { return }
            self?.finish(false)
        }
    }

    private func enqueue(_ data: Data, format: AudioStreamBasicDescription, token: UUID) {
        guard route == HeadphoneRoute.current(), let route, !data.isEmpty else { return finish(false) }
        if queue == nil {
            var asbd = format
            var output: AudioQueueRef?
            guard AudioQueueNewOutput(&asbd, { _, q, buffer in
                AudioQueueFreeBuffer(q, buffer)
            }, nil, nil, nil, 0, &output) == noErr, let output else { return finish(false) }
            queue = output
            let uid = route.uid as CFString
            var reference = Unmanaged.passUnretained(uid)
            let result = withUnsafeBytes(of: &reference) {
                AudioQueueSetProperty(output, kAudioQueueProperty_CurrentDevice, $0.baseAddress!, UInt32($0.count))
            }
            guard result == noErr,
                  isBound(output, to: route) else { return finish(false) }
        }
        guard let queue, isBound(queue, to: route), format.mBytesPerFrame > 0, format.mSampleRate > 0 else {
            return finish(false)
        }
        seconds += Double(data.count) / Double(format.mBytesPerFrame) / format.mSampleRate
        var buffer: AudioQueueBufferRef?
        guard AudioQueueAllocateBuffer(queue, UInt32(data.count), &buffer) == noErr, let buffer else {
            return finish(false)
        }
        data.copyBytes(to: buffer.pointee.mAudioData.assumingMemoryBound(to: UInt8.self), count: data.count)
        buffer.pointee.mAudioDataByteSize = UInt32(data.count)
        guard AudioQueueEnqueueBuffer(queue, buffer, 0, nil) == noErr else {
            AudioQueueFreeBuffer(queue, buffer)
            return finish(false)
        }
        // Queue all synthesized chunks before starting; this avoids gaps and makes a single
        // non-immediate stop signal the end of actual playback rather than synthesis.
    }

    private func isBound(_ queue: AudioQueueRef, to route: HeadphoneRoute) -> Bool {
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioQueueGetProperty(queue, kAudioQueueProperty_CurrentDevice, &value, &size) == noErr else { return false }
        return value?.takeRetainedValue() as String? == route.uid
    }

    private func drain() {
        guard let queue, let route, HeadphoneRoute.current() == route, isBound(queue, to: route) else {
            return finish(false)
        }
        guard seconds > 0, AudioQueuePrime(queue, 0, nil) == noErr,
              HeadphoneRoute.current() == route, isBound(queue, to: route),
              AudioQueueStart(queue, nil) == noErr else { return finish(false) }
        let began = ProcessInfo.processInfo.systemUptime
        guard AudioQueueStop(queue, false) == noErr else { return finish(false) }
        let token = generation
        Task { @MainActor [weak self] in
            var hasRun = false
            while let self, self.generation == token, let queue = self.queue {
                guard HeadphoneRoute.current() == route, self.isBound(queue, to: route) else {
                    self.finish(false); return
                }
                var running: UInt32 = 0
                var size = UInt32(MemoryLayout<UInt32>.size)
                guard AudioQueueGetProperty(queue, kAudioQueueProperty_IsRunning, &running, &size) == noErr else {
                    self.finish(false); return
                }
                let elapsed = ProcessInfo.processInfo.systemUptime - began
                if running != 0 {
                    hasRun = true
                } else if hasRun {
                    // An interruption can stop the queue before all of the prompt has played.
                    self.finish(elapsed + 0.25 >= self.seconds)
                    return
                } else if elapsed > max(1, self.seconds + 0.5) {
                    self.finish(false)
                    return
                }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    private func finish(_ success: Bool) {
        let callback = completion
        stop()
        callback?(success)
    }
}

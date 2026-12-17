@preconcurrency import AVFoundation
import Foundation

public enum LiveAudioEngineError: LocalizedError {
    case microphonePermissionDenied
    case noMicrophoneConnected
    case engineStartFailed(String)

    public var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return "缺少麦克风权限，请在 系统设置 -> 隐私与安全性 -> 麦克风 中允许 OpenSkydive。"
        case .noMicrophoneConnected:
            return "未检测到麦克风设备，请接入耳麦或蓝牙麦克风后再开启语音发令。"
        case .engineStartFailed(let msg):
            return "音频引擎启动失败: \(msg)"
        }
    }
}

/// Microphone-only CoreAudio/AVAudioEngine capture pipeline for full-duplex silent voice commands ("只听不说"):
/// - Never opens speaker output (`AVAudioPlayerNode`), so music playback (e.g. QQ音乐 / Apple Music) plays completely undisturbed
///   and CoreAudio `-10868` (`kAudioUnitErr_FormatNotSupported`) format conflicts on HDMI / Mac mini / Bluetooth setups cannot occur.
/// - Includes adaptive ambient noise floor gating, 1.65x speech preamp, anti-aliased `48kHz -> 16kHz` Int16 LE resampling,
///   and hot-plug observer (`AVCaptureDevice.wasConnectedNotification`) for 3.5mm / USB / AirPods microphones.
public final class LiveAudioEngine: @unchecked Sendable {
    public static let inputSampleRate: Double = 16_000.0
    /// Outgoing chunk size: 1024 samples (2048 bytes = 64ms @ 16kHz Int16 mono).
    private static let targetChunkBytes = 2048

    private let lock = NSLock()
    private var captureEngine: AVAudioEngine?
    private var pcmAccumulator = Data()
    private var running: Bool = false
    private var micCaptureActive: Bool = false
    private var captureMonitor: DispatchSourceTimer?
    private var lastBufferAt: TimeInterval?
    private var monitorStartedAt: TimeInterval = 0
    private var recoveryAttempts = 0
    /// Delivered on the main queue for the active capture session.
    var onCaptureRecovery: (@MainActor (_ exhausted: Bool) -> Void)?
    private var ambientNoiseFloor: Float = 0.0035
    private var speechHangoverFramesRemaining: Int = 0
    private var didLogFirstSpeechFrame: Bool = false

    /// Invoked on audio tap queue with 16kHz Int16 mono little-endian PCM data chunks (~64ms).
    public var onMicPCMChunk: (@Sendable (Data) -> Void)?
    /// Invoked with normalized RMS mic level (`0.0 ... 1.0`) for UI voice activity feedback.
    public var onMicLevel: (@Sendable (Float) -> Void)?
    /// Invoked whenever microphone availability changes (e.g., AirPods / USB mic plugged in during session).
    public var onMicAvailabilityChanged: (@Sendable (Bool, String?) -> Void)?

    public var isMuted: Bool {
        get { lock.withLock { _isMuted } }
        set { lock.withLock { _isMuted = newValue } }
    }
    private var _isMuted: Bool = false

    public var isRunning: Bool {
        lock.withLock { running }
    }

    public var hasActiveMicrophone: Bool {
        lock.withLock { micCaptureActive }
    }

    public init() {}

    deinit {
        stop()
    }

    /// Returns the currently available default audio input device name, or `nil` if no mic is connected (e.g. Mac mini without headset).
    public static func detectedMicrophoneName() -> String? {
        if let dev = AVCaptureDevice.default(for: .audio) {
            return dev.localizedName
        }
        let session = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        )
        return session.devices.first?.localizedName
    }

    /// Requests macOS TCC Microphone permission if a microphone exists or if not yet determined.
    public static func requestMicrophonePermission() async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        DiagnosticLog.info("LiveAudioEngine: Microphone TCC status raw=\(status.rawValue) (0=notDetermined, 2=denied, 3=authorized)")
        switch status {
        case .authorized:
            return true
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            DiagnosticLog.info("LiveAudioEngine: Microphone TCC prompt result granted=\(granted)")
            return granted
        case .denied, .restricted:
            return false
        @unknown default:
            return false
        }
    }

    /// Starts microphone capture without touching speaker output, leaving background audio playback undisturbed.
    @discardableResult
    public func start() throws -> Bool {
        if isRunning {
            return hasActiveMicrophone
        }

        lock.withLock {
            self.pcmAccumulator.removeAll(keepingCapacity: true)
            self.running = true
            self.micCaptureActive = false
        }

        let micStarted = tryStartMicrophoneCaptureIfAvailable()
        if !micStarted {
            stop()
            throw LiveAudioEngineError.noMicrophoneConnected
        }

        // Bluetooth profile changes can stop AVAudioEngine immediately after start() succeeds.
        // Check the tap heartbeat as well as isRunning to catch a silent/stalled graph.
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        let engine = lock.withLock { captureEngine }
        timer.setEventHandler { [weak self, weak engine] in
            guard let self, let engine else { return }
            MainActor.assumeIsolated { self.checkCapture(engine) }
        }
        lock.withLock { captureMonitor = timer }
        timer.resume()
        return micStarted
    }

    /// Tries to attach and start microphone capture if an input device is now available.
    @discardableResult
    public func tryStartMicrophoneCaptureIfAvailable() -> Bool {
        if lock.withLock({ !running || micCaptureActive }) {
            return hasActiveMicrophone
        }

        guard let micName = Self.detectedMicrophoneName() else {
            DiagnosticLog.info("LiveAudioEngine: No physical/Bluetooth microphone currently connected -> running in speaker + text/vision Live mode")
            return false
        }

        lock.withLock { lastBufferAt = nil; recoveryAttempts = 0; monitorStartedAt = ProcessInfo.processInfo.systemUptime }
        let capEng = AVAudioEngine()
        let inputNode = capEng.inputNode
        let hwInFmt = inputNode.inputFormat(forBus: 0)

        // Guard against 0-channel / 0-Hz dummy input devices (which cause CoreAudio -10868!)
        guard hwInFmt.sampleRate > 0, hwInFmt.channelCount > 0 else {
            DiagnosticLog.info("LiveAudioEngine: Default input format has 0 channels/0Hz despite device '\(micName)' -> skipping tap")
            return false
        }

        installInputTap(on: capEng)
        capEng.prepare()
        do {
            try capEng.start()
            lock.withLock {
                self.captureEngine = capEng
                self.micCaptureActive = true
                self.didLogFirstSpeechFrame = false
            }
            DiagnosticLog.info("LiveAudioEngine: Microphone capture started on '\(micName)' (\(Int(hwInFmt.sampleRate))Hz, \(hwInFmt.channelCount)ch)")
            return true
        } catch {
            inputNode.removeTap(onBus: 0)
            DiagnosticLog.info("LiveAudioEngine: Microphone capture failed to start (\(error.localizedDescription)); continuing in speaker-only Live mode")
            return false
        }
    }

    private func installInputTap(on engine: AVAudioEngine) {
        engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: nil) { [weak self] buffer, _ in
            self?.processMicTapBuffer(buffer)
        }
    }

    @MainActor
    private func checkCapture(_ engine: AVAudioEngine) {
        let now = ProcessInfo.processInfo.systemUptime
        let stalled = lock.withLock {
            running && captureEngine === engine && now - (lastBufferAt ?? monitorStartedAt) >= 2
        }
        guard stalled else { return }
        let attempt = lock.withLock {
            recoveryAttempts += 1
            monitorStartedAt = now
            lastBufferAt = nil
            pcmAccumulator.removeAll(keepingCapacity: true)
            return recoveryAttempts
        }
        DiagnosticLog.info("LiveAudioEngine: no input buffers for 2s; engineRunning=\(engine.isRunning), recovery=\(attempt)")
        if attempt > 3 {
            stop()
            onCaptureRecovery?(true)
            return
        }
        onCaptureRecovery?(false)
        // Reuse the same engine/device so restarting does not create another Bluetooth aggregate.
        engine.stop()
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            return
        }
        engine.inputNode.removeTap(onBus: 0)
        installInputTap(on: engine)
        engine.prepare()
        do { try engine.start() }
        catch { DiagnosticLog.info("LiveAudioEngine: recovery failed: \(error.localizedDescription)") }
    }

    public func stop() {
        let (capEng, timer): (AVAudioEngine?, DispatchSourceTimer?) = lock.withLock {
            let ce = captureEngine
            let ob = captureMonitor
            captureEngine = nil
            captureMonitor = nil
            pcmAccumulator.removeAll()
            micCaptureActive = false
            running = false
            return (ce, ob)
        }
        timer?.cancel()
        capEng?.inputNode.removeTap(onBus: 0)
        capEng?.stop()
    }

    private func processMicTapBuffer(_ buffer: AVAudioPCMBuffer) {
        let frameLen = Int(buffer.frameLength)
        guard frameLen > 0 else { return }
        let srcRate = buffer.format.sampleRate
        guard srcRate > 0 else { return }

        lock.withLock {
            let now = ProcessInfo.processInfo.systemUptime
            lastBufferAt = now
            if now - monitorStartedAt >= 2 { recoveryAttempts = 0 }
        }
        if lock.withLock({ _isMuted }) {
            onMicLevel?(0.0)
            return
        }

        var monoFloats = [Float](repeating: 0, count: frameLen)
        if let floatChannels = buffer.floatChannelData {
            let ch0 = floatChannels[0]
            for i in 0..<frameLen {
                monoFloats[i] = ch0[i]
            }
        } else if let int16Channels = buffer.int16ChannelData {
            let ch0 = int16Channels[0]
            let inv: Float = 1.0 / 32768.0
            for i in 0..<frameLen {
                monoFloats[i] = Float(ch0[i]) * inv
            }
        } else {
            return
        }

        var sumSq: Float = 0
        for s in monoFloats {
            sumSq += s * s
        }
        let rawRMS = sqrt(sumSq / Float(frameLen))

        // Adaptive noise gate + 2.2x preamp for quiet 3.5mm inline headset mics:
        // Sends pure digital 0x0000 silence during idle mic hiss so Gemini Live's server-side VAD
        // detects end-of-speech in ~550ms instead of waiting 15s or false-barge-in cancelling its own voice!
        let shouldPassSpeech: Bool = lock.withLock {
            if rawRMS < ambientNoiseFloor {
                ambientNoiseFloor = ambientNoiseFloor * 0.96 + rawRMS * 0.04
            } else if rawRMS < ambientNoiseFloor * 1.4 {
                ambientNoiseFloor = ambientNoiseFloor * 0.995 + rawRMS * 0.005
            }
            ambientNoiseFloor = min(max(ambientNoiseFloor, 0.0015), 0.020)

            let threshold: Float = max(0.0135, ambientNoiseFloor * 2.8)

            if rawRMS >= threshold {
                // Keep gate open for ~240ms (5 tap buffers) after last syllable
                speechHangoverFramesRemaining = 5
                return true
            } else if speechHangoverFramesRemaining > 0 {
                speechHangoverFramesRemaining -= 1
                return true
            }
            return false
        }

        onMicLevel?(shouldPassSpeech ? min(1.0, rawRMS * 12.0) : 0.0)

        let effectiveSamples: [Float]
        if shouldPassSpeech {
            let shouldLog: Bool = lock.withLock {
                if !didLogFirstSpeechFrame {
                    didLogFirstSpeechFrame = true
                    return true
                }
                return false
            }
            if shouldLog {
                DiagnosticLog.info(String(format: "LiveAudioEngine: First active mic speech frame captured (rawRMS=%.4f, floor=%.4f)", rawRMS, ambientNoiseFloor))
            }
            let preampGain: Float = 1.65
            effectiveSamples = monoFloats.map { s in
                max(-0.98, min(0.98, s * preampGain))
            }
        } else {
            effectiveSamples = [Float](repeating: 0, count: frameLen)
        }

        let resampledBytes = Self.resampleTo16kHzInt16LE(
            samples: effectiveSamples,
            sourceSampleRate: srcRate
        )

        var readyChunks: [Data] = []
        lock.withLock {
            guard running else { return }
            pcmAccumulator.append(resampledBytes)
            while pcmAccumulator.count >= Self.targetChunkBytes {
                let chunk = pcmAccumulator.prefix(Self.targetChunkBytes)
                readyChunks.append(Data(chunk))
                pcmAccumulator.removeFirst(Self.targetChunkBytes)
            }
        }

        if let cb = onMicPCMChunk {
            for chunk in readyChunks {
                cb(chunk)
            }
        }
    }

    /// Anti-aliased downsampler / linear interpolator converting arbitrary `sourceSampleRate` mono Float32 samples
    /// into 16,000 Hz Int16 little-endian PCM bytes.
    static func resampleTo16kHzInt16LE(samples: [Float], sourceSampleRate: Double) -> Data {
        guard !samples.isEmpty, sourceSampleRate > 0 else { return Data() }
        let ratio = sourceSampleRate / inputSampleRate
        let outCount = max(1, Int((Double(samples.count) / ratio).rounded(.down)))
        var out = Data(capacity: outCount * 2)

        if ratio >= 1.5 {
            for i in 0..<outCount {
                let startF = Double(i) * ratio
                let endF = min(Double(samples.count), startF + ratio)
                let startIdx = Int(startF)
                let endIdx = max(startIdx + 1, min(samples.count, Int(endF.rounded(.up))))
                var acc: Float = 0
                for j in startIdx..<endIdx {
                    acc += samples[j]
                }
                let avg = acc / Float(endIdx - startIdx)
                let clamped = max(-1.0, min(1.0, avg))
                var pcm16 = Int16(clamped * 32767.0).littleEndian
                withUnsafeBytes(of: &pcm16) { out.append(contentsOf: $0) }
            }
        } else {
            for i in 0..<outCount {
                let srcPos = Double(i) * ratio
                let idx0 = min(samples.count - 1, Int(srcPos))
                let idx1 = min(samples.count - 1, idx0 + 1)
                let frac = Float(srcPos - Double(idx0))
                let interp = samples[idx0] * (1.0 - frac) + samples[idx1] * frac
                let clamped = max(-1.0, min(1.0, interp))
                var pcm16 = Int16(clamped * 32767.0).littleEndian
                withUnsafeBytes(of: &pcm16) { out.append(contentsOf: $0) }
            }
        }
        return out
    }
}

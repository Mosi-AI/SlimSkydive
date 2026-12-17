import Darwin
import Foundation

public struct VoiceInputSettings {
    public var local: Bool
    public var language: String
    public var chunkMS: Int
    public var threads: Int
    public var silenceMS: Int

    public static let languages = ["zh", "en", "auto"]
    public static let chunkSizes = [160, 320]
    public static let threadCounts = [1, 2, 4, 6, 8]
    public static let silenceIntervals = [400, 600, 800, 1000, 1200, 1600]

    public init(defaults: UserDefaults = .standard) {
        local = defaults.bool(forKey: "voice.local")
        let hint = defaults.string(forKey: "voice.language") ?? ""
        language = Self.languages.contains(hint) ? hint : "zh"
        let chunk = defaults.integer(forKey: "voice.chunkMS")
        chunkMS = Self.chunkSizes.contains(chunk) ? chunk : 320
        let count = defaults.integer(forKey: "voice.threads")
        threads = Self.threadCounts.contains(count) ? count : 4
        let interval = defaults.integer(forKey: "voice.silenceMS")
        silenceMS = Self.silenceIntervals.contains(interval) ? interval : 800
    }

    public func save(to defaults: UserDefaults = .standard) {
        defaults.set(local, forKey: "voice.local")
        defaults.set(language, forKey: "voice.language")
        defaults.set(chunkMS, forKey: "voice.chunkMS")
        defaults.set(threads, forKey: "voice.threads")
        defaults.set(silenceMS, forKey: "voice.silenceMS")
    }
}

/// One subprocess per listening session. Audio writes and model loading stay off the UI thread.
@MainActor
final class LocalSpeechRecognizer {
    struct Event: Decodable, Sendable {
        let kind: String
        let text: String
        let generation: Int
        let stage: Int?
        let startNS: UInt64?
        let endNS: UInt64?
    }

    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let frames = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingOldest(40))
    private var generation = 0
    private var didDecodeAudio = false
    private var decodeSpan: UUID?
    private var loadSpan: UUID?
    private var stopped = false
    var onEvent: ((Event) -> Void)?
    var onFailure: ((String) -> Void)?

    func start(_ settings: VoiceInputSettings) throws {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "SlimSkydive/asr")
        let python = root.appending(path: "venv/bin/python")
        let model = root.appending(path: "model-\(settings.chunkMS)")
        let files = ["encoder.int8.onnx", "decoder.int8.onnx", "joiner.int8.onnx", "tokens.txt"]
        guard FileManager.default.isExecutableFile(atPath: python.path),
              files.allSatisfy({ FileManager.default.isReadableFile(atPath: model.appending(path: $0).path) }) else {
            throw NSError(domain: "LocalASR", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "本地识别环境或模型缺失，请在仓库运行 scripts/setup-local-asr.sh。"])
        }
        let script = Bundle.main.url(forResource: "asr_worker", withExtension: "py")
            ?? Bundle.module.url(forResource: "asr_worker", withExtension: "py")!
        process.executableURL = python
        process.arguments = ["-I", script.path, model.path, settings.language, String(settings.threads), String(settings.silenceMS)]
        process.standardInput = input
        process.standardOutput = output
        let writer = input.fileHandleForWriting
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        try process.run()
        loadSpan = ActivityTimeline.shared.begin(.modelLoad)

        Task.detached { [stream = frames.stream] in
            defer { try? writer.close() }
            for await frame in stream {
                do { try writer.write(contentsOf: frame) } catch { break }
            }
        }
        Task.detached { [weak self, reader = output.fileHandleForReading] in
            defer { try? reader.close() }
            var pending = Data()
            do {
                while true {
                    let chunk = reader.availableData
                    if chunk.isEmpty { break }
                    pending.append(chunk)
                    while let end = pending.firstIndex(of: 10) {
                        let event = try JSONDecoder().decode(Event.self, from: pending[..<end])
                        pending.removeSubrange(...end)
                        await self?.receive(event)
                    }
                }
                await self?.fail("本地识别进程已退出，请检查本地环境或重新开启语音。")
            } catch {
                await self?.fail(error.localizedDescription)
            }
        }
    }

    func send(_ pcm: Data) {
        var size = UInt32(pcm.count).littleEndian
        var frame = Data([0x41])
        withUnsafeBytes(of: &size) { frame.append(contentsOf: $0) }
        frame.append(pcm)
        enqueue(frame)
    }

    func discardUtterance() {
        generation += 1
        enqueue(Data([0x52]))
    }

    private func enqueue(_ frame: Data) {
        if case .dropped = frames.continuation.yield(frame) {
            fail("本地识别处理落后于音频输入。请调整线程数后重试。")
        }
    }

    private func receive(_ event: Event) {
        guard !stopped else { return }
        if event.kind == "decodeStarted", let start = event.startNS {
            decodeSpan = ActivityTimeline.shared.begin(.localDecode, at: start)
            return
        }
        if event.kind == "decode", let decodeSpan, let end = event.endNS {
            ActivityTimeline.shared.end(decodeSpan, at: end)
            self.decodeSpan = nil
            if !didDecodeAudio {
                didDecodeAudio = true
                DiagnosticLog.info("LocalASR: first audio block decoded")
            }
        }
        if event.kind == "ready" { finishLoading() }
        if event.kind == "error" { fail(event.text); return }
        if event.kind == "ready" || event.kind == "loading" || event.generation == generation { onEvent?(event) }
    }

    private func fail(_ message: String) {
        guard !stopped else { return }
        stop()
        onFailure?(message)
    }

    private func finishLoading() {
        if let loadSpan { ActivityTimeline.shared.end(loadSpan) }
        loadSpan = nil
    }

    func stop() {
        if let decodeSpan { ActivityTimeline.shared.end(decodeSpan) }
        decodeSpan = nil
        finishLoading()
        stopped = true
        frames.continuation.finish()
        if process.isRunning { process.terminate() }
    }
}

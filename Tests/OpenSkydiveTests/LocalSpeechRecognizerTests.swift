import AVFoundation
import Foundation
import Testing
@testable import OpenSkydiveCore

@Suite("Local streaming ASR")
struct LocalSpeechRecognizerTests {
    @Test func voicePreferences() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = VoiceInputSettings(defaults: defaults)
        #expect(!settings.local)
        settings.local = true
        settings.chunkMS = 160
        settings.language = "en"
        settings.threads = 2
        settings.silenceMS = 600
        settings.save(to: defaults)
        let saved = VoiceInputSettings(defaults: defaults)
        #expect(saved.chunkMS == 160)
        #expect(saved.local && saved.language == "en" && saved.threads == 2 && saved.silenceMS == 600)
        defaults.set(-2, forKey: "voice.threads")
        #expect(VoiceInputSettings(defaults: defaults).threads == 4)
    }

    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SLIM_TEST_LOCAL_ASR"] == "1"), arguments: VoiceInputSettings.chunkSizes)
    func streamingMandarin(chunkMS: Int) async throws {
        let wav = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["-v", "Tingting", "-r", "165", "--file-format=WAVE", "--data-format=LEI16@16000",
                         "-o", wav.path, "请打开浏览器，然后搜索今天的天气预报。"]
        try say.run()
        say.waitUntilExit()
        try #require(say.terminationStatus == 0)

        let file = try AVAudioFile(forReading: wav, commonFormat: .pcmFormatInt16, interleaved: false)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: UInt32(file.length)))
        try file.read(into: buffer)
        let samples = try #require(buffer.int16ChannelData)
        var audio = Data(bytes: samples[0], count: Int(buffer.frameLength) * 2)
        let speechBytes = audio.count
        audio.append(Data(count: 64000))

        let recognizer = LocalSpeechRecognizer()
        defer { recognizer.stop() }
        var ready = false
        var stages: [Int] = []
        var decodeSpans = 0
        var partialDuringSpeech = false
        var finals: [String] = []
        var failure: String?
        var sent = 0
        recognizer.onEvent = { event in
            if event.kind == "loading", let stage = event.stage { stages.append(stage) }
            if event.kind == "ready" {
                #expect(stages == [1, 2, 3])
                ready = true
            }
            if event.kind == "decode", let start = event.startNS, let end = event.endNS {
                let now = DispatchTime.now().uptimeNanoseconds
                #expect(start < end && end <= now && now - end < 5_000_000_000)
                decodeSpans += 1
            }
            if event.kind == "partial", sent < speechBytes { partialDuringSpeech = true }
            if event.kind == "final" { finals.append(event.text) }
        }
        recognizer.onFailure = { failure = $0 }
        var settings = VoiceInputSettings()
        settings.chunkMS = chunkMS
        settings.language = "zh"
        settings.threads = 4
        settings.silenceMS = 800
        try recognizer.start(settings)
        let deadline = ContinuousClock.now + .seconds(30)
        while !ready && failure == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(ready, "ASR startup: \(failure ?? "timeout")")
        while sent < audio.count {
            let end = min(sent + 2048, audio.count)
            recognizer.send(audio.subdata(in: sent..<end))
            sent = end
            try await Task.sleep(for: .milliseconds(64))
        }
        #expect(failure == nil)
        #expect(decodeSpans > 0)
        #expect(partialDuringSpeech)
        #expect(finals.count == 1)
        #expect(finals.first?.contains("浏览器") == true)
        #expect(finals.first?.contains("天气预报") == true)
    }
}

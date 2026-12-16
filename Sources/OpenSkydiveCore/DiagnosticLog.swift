import Foundation

public enum DiagnosticLog {
    public static let logFilePath = "/tmp/openskydive.log"
    private static let lock = NSLock()

    public static func info(_ message: String) {
        let ts = ISO8601DateFormatter().string(from: Date())
        let line = "[\(ts)] \(message)\n"
        print(line, terminator: "")
        guard let data = line.data(using: .utf8) else { return }
        lock.withLock {
            if FileManager.default.fileExists(atPath: logFilePath),
               let fh = FileHandle(forWritingAtPath: logFilePath) {
                defer { try? fh.close() }
                _ = try? fh.seekToEnd()
                try? fh.write(contentsOf: data)
            } else {
                try? data.write(to: URL(fileURLWithPath: logFilePath))
            }
        }
    }
}

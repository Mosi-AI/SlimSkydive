import Foundation
import SlimSkydiveCore

/// Local tools run with the user's privileges. Approval is enforced at the session boundary via `SafetyPolicy`.
enum LocalWorkspaceTools {
    private static let maxOutputBytes = 6_144
    private static let maxReadBytes = 36_864
    private static let maxReadLines = 650

    static func readFile(path rawPath: String, startLine: Int? = nil, endLine: Int? = nil) throws -> String {
        if let denied = SafetyPolicy.workspaceReadDenialReason(for: rawPath) {
            throw SlimSkydiveError(denied)
        }
        let expanded = (rawPath as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw SlimSkydiveError("目标文件不存在：\(url.path)")
        }
        let contents = try String(contentsOf: url, encoding: .utf8)
        let lines = contents.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let total = lines.count
        let start = max(1, min(total, startLine ?? 1))
        let requestedEnd = endLine.map { max(start, min(total, $0)) } ?? min(total, start + maxReadLines - 1)
        let cappedEnd = min(requestedEnd, start + maxReadLines - 1)
        var out = "[\(url.path): lines \(start)–\(cappedEnd) of \(total)]\n"
        var byteBudget = maxReadBytes - out.utf8.count
        var lastLine = start - 1
        for lineNo in start...cappedEnd {
            let formatted = "\(lineNo)| \(lines[lineNo - 1])\n"
            let len = formatted.utf8.count
            if len > byteBudget && lastLine >= start {
                out += "...(truncated at \(maxReadBytes) bytes; continue with startLine=\(lineNo))"
                return out
            }
            out += formatted
            byteBudget -= len
            lastLine = lineNo
        }
        if cappedEnd < total {
            out += "...(\(total - cappedEnd) more lines; continue with startLine=\(cappedEnd + 1))"
        }
        return out
    }

    static func writeFile(path rawPath: String, content: String, overwrite: Bool) throws -> String {
        if let denied = SafetyPolicy.workspaceWriteDenialReason(for: rawPath) {
            throw SlimSkydiveError(denied)
        }
        let expanded = (rawPath as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        return try performWrite(to: url, content: content, overwrite: overwrite)
    }

    private static func performWrite(to url: URL, content: String, overwrite: Bool) throws -> String {
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) && !overwrite {
            throw SlimSkydiveError("目标文件已存在且 overwrite=false：\(url.path)")
        }
        let data = Data(content.utf8)
        guard data.count <= SafetyPolicy.maxWorkspaceWriteBytes else {
            throw SlimSkydiveError("写入内容超出上限 (\(SafetyPolicy.maxWorkspaceWriteBytes) bytes)。")
        }
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: overwrite ? .atomic : .withoutOverwriting)
        return "已写入 \(data.count) bytes -> \(url.path)"
    }

    static func editFile(path rawPath: String, target: String, replacement: String) throws -> String {
        if let denied = SafetyPolicy.workspaceWriteDenialReason(for: rawPath) {
            throw SlimSkydiveError(denied)
        }
        let expanded = (rawPath as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw SlimSkydiveError("目标文件不存在：\(url.path)")
        }
        guard !target.isEmpty else {
            throw SlimSkydiveError("edit_file 的 target 不能为空。")
        }
        let existing = try String(contentsOf: url, encoding: .utf8)
        let pieces = existing.components(separatedBy: target)
        let count = pieces.count - 1
        guard count > 0 else {
            let totalLines = existing.split(separator: "\n", omittingEmptySubsequences: false).count
            throw SlimSkydiveError("未在 \(url.lastPathComponent)（共 \(totalLines) 行）中找到匹配的 target 文本；请先用 read_file 确认准确原文。")
        }
        let firstLine = pieces[0].reduce(into: 1) { acc, ch in if ch == "\n" { acc += 1 } }
        let updated = pieces.joined(separator: replacement)
        let data = Data(updated.utf8)
        guard data.count <= SafetyPolicy.maxWorkspaceWriteBytes else {
            throw SlimSkydiveError("修改后文件超出上限 (\(SafetyPolicy.maxWorkspaceWriteBytes) bytes)。")
        }
        try data.write(to: url, options: .atomic)
        return "已替换 \(count) 处（第 \(firstLine) 行起，\(existing.utf8.count)B → \(data.count)B） -> \(url.path)"
    }

    static func directory(_ cwd: String?) -> URL {
        guard let cwd, !cwd.isEmpty else { return FileManager.default.homeDirectoryForCurrentUser }
        return URL(fileURLWithPath: (cwd as NSString).expandingTildeInPath)
            .standardizedFileURL.resolvingSymlinksInPath()
    }

    static func approvalDetails(_ step: AgentStep) -> String? {
        switch step {
        case .runCommand(let command, let cwd, let timeout):
            return "目录  \(directory(cwd).path)\n超时  \(max(500, min(60_000, timeout))) ms\n命令输出将返回给当前模型，请勿运行会输出密钥或隐私的命令。\n\n\(command)"
        case .readFile(let path, let startLine, let endLine):
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            let range = (startLine != nil || endLine != nil) ? " (\(startLine ?? 1)–\(endLine.map(String.init) ?? "末尾"))" : ""
            return "目标  \(url.standardizedFileURL.resolvingSymlinksInPath().path)\(range)"
        case .writeFile(let path, _, let overwrite):
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            return "目标  \(url.standardizedFileURL.resolvingSymlinksInPath().path)\n允许覆盖  \(overwrite ? "是" : "否")"
        case .editFile(let path, let target, let replacement):
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            return "目标  \(url.standardizedFileURL.resolvingSymlinksInPath().path)\n--- 替换前 ---\n\(target.prefix(500))\n--- 替换后 ---\n\(replacement.prefix(500))"
        default:
            return nil
        }
    }

    /// Synchronizes cancellation before launch and during execution. Never signal the
    /// host's process group when Foundation did not create a private one.
    private final class Command: @unchecked Sendable {
        private let lock = NSLock()
        private let process = Process()
        private var stopped = false

        func stop() {
            lock.withLock {
                stopped = true
                guard process.isRunning else { return }
                let pid = process.processIdentifier
                guard pid > 1 else { return }
                let target = getpgid(pid) == pid ? -pid : pid
                _ = kill(target, SIGKILL)
            }
        }

        func launch(_ command: String, directory: URL, out: Pipe, err: Pipe) throws {
            try lock.withLock {
                guard !stopped else { throw CancellationError() }
                process.executableURL = URL(fileURLWithPath: "/bin/zsh")
                process.arguments = ["-c", command]
                process.currentDirectoryURL = directory
                var env = ProcessInfo.processInfo.environment
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                let extraPaths = ["/opt/homebrew/bin", "/opt/homebrew/sbin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.cargo/bin"]
                let currentPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
                let existing = Set(currentPath.split(separator: ":").map(String.init))
                let missing = extraPaths.filter { !existing.contains($0) }
                if !missing.isEmpty {
                    env["PATH"] = (missing + [currentPath]).joined(separator: ":")
                }
                process.environment = env
                process.standardInput = FileHandle.nullDevice
                process.standardOutput = out
                process.standardError = err
                try process.run()
            }
        }

        func wait() -> Int32 {
            process.waitUntilExit()
            return process.terminationStatus
        }
    }

    private static func drain(_ pipe: Pipe) -> Data {
        let handle = pipe.fileHandleForReading
        var prefix = Data()
        while true {
            let chunk = handle.readData(ofLength: 16_384)
            if chunk.isEmpty { return prefix }
            if prefix.count <= maxOutputBytes {
                prefix.append(chunk.prefix(maxOutputBytes + 1 - prefix.count))
            }
        }
    }

    static func runCommand(_ command: String, cwd: String?, timeoutMs: Int) async throws -> String {
        if let denied = SafetyPolicy.commandDenialReason(for: command) { throw SlimSkydiveError(denied) }
        let timeout = max(500, min(60_000, timeoutMs))
        let directory = directory(cwd)
        let job = Command()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result: String = try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    let out = Pipe(), err = Pipe()
                    do {
                        try job.launch(command, directory: directory, out: out, err: err)
                    } catch {
                        continuation.resume(throwing: error)
                        return
                    }
                    let timedOut = Latest(false)
                    let timer = DispatchWorkItem {
                        timedOut.replace(true)
                        job.stop()
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(timeout), execute: timer)
                    let group = DispatchGroup()
                    let stdout = Latest<Data>(), stderr = Latest<Data>()
                    for (pipe, box) in [(out, stdout), (err, stderr)] {
                        DispatchQueue.global(qos: .utility).async(group: group) {
                            box.replace(drain(pipe))
                        }
                    }
                    let code = job.wait()
                    timer.cancel()
                    // Detached descendants may hold inherited pipe descriptors.
                    let drained = group.wait(timeout: .now() + .milliseconds(500)) == .success
                    var parts = [timedOut.load() == true ? "TIMEOUT(\(timeout)ms)" : "exitCode=\(code)"]
                    for (label, box) in [("stdout", stdout), ("stderr", stderr)] {
                        if let data = box.load(), !data.isEmpty {
                            parts.append(label + "=" + truncatedUTF8(data, limit: maxOutputBytes))
                        }
                    }
                    if !drained { parts.append("输出管道未关闭，子进程状态未知") }
                    continuation.resume(returning: parts.joined(separator: " | "))
                }
            }
            try Task.checkCancellation()
            return result
        } onCancel: {
            job.stop()
        }
    }

    private static func truncatedUTF8(_ data: Data, limit: Int) -> String {
        guard !data.isEmpty else { return "" }
        let slice = data.prefix(limit)
        let text = String(decoding: slice, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return data.count > limit ? text + "…(truncated)" : text
    }
}

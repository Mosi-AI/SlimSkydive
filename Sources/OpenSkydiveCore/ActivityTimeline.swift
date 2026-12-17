import Foundation

public enum ActivityLane: Int, CaseIterable, Sendable {
    case modelLoad, localDecode, cloudTranscript, screenPrefetch, screenshot, accessibility, apiWarmup, apiWait, apiStream, action

    public var title: String {
        switch self {
        case .modelLoad: "ASR 模型加载"
        case .localDecode: "ASR 本地解码"
        case .cloudTranscript: "云端转写到达"
        case .screenPrefetch: "屏幕帧入缓存"
        case .screenshot: "取帧及编码"
        case .accessibility: "AX 控件读取"
        case .apiWarmup: "API 预连接"
        case .apiWait: "LLM 等待首字"
        case .apiStream: "LLM 流式响应"
        case .action: "桌面动作"
        }
    }
    public var mask: Int { 1 << rawValue }
}

/// Fixed-size, monotonic time buckets. Each bit means that work overlapped that slice.
public final class ActivityTimeline: @unchecked Sendable {
    public static let shared = ActivityTimeline()
    public static let sliceNS = 250_000_000
    public static let capacity = 120
    public struct Snapshot: Sendable {
        public let masks: [Int]
        /// Wall time at the right-hand boundary of the latest 250 ms bucket.
        public let rightEdge: Date
    }
    private struct Bucket {
        var tick = Int.min
        var mask = 0
    }
    private let lock = NSLock()
    private var buckets = Array(repeating: Bucket(), count: capacity)
    private var open: [UUID: (ActivityLane, UInt64)] = [:]

    public func begin(_ lane: ActivityLane, at start: UInt64 = DispatchTime.now().uptimeNanoseconds) -> UUID {
        let id = UUID()
        lock.withLock { open[id] = (lane, start) }
        return id
    }
    public func end(_ id: UUID, at end: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        lock.withLock {
            guard let (lane, start) = open.removeValue(forKey: id) else { return }
            store(lane, from: start, to: end)
        }
    }
    public func record(_ lane: ActivityLane, from start: UInt64, to end: UInt64) {
        lock.withLock { store(lane, from: start, to: end) }
    }
    public func mark(_ lane: ActivityLane) {
        let now = DispatchTime.now().uptimeNanoseconds
        record(lane, from: now, to: now)
    }
    private func store(_ lane: ActivityLane, from start: UInt64, to end: UInt64) {
        guard end >= start else { return }
        let last = Int((end > start ? end - 1 : end) / UInt64(Self.sliceNS))
        let first = max(Int(start / UInt64(Self.sliceNS)), last - Self.capacity + 1)
        for tick in first...last {
            let i = tick % Self.capacity
            if buckets[i].tick < tick { buckets[i] = Bucket(tick: tick, mask: 0) }
            if buckets[i].tick == tick { buckets[i].mask |= lane.mask }
        }
    }

    public func snapshot(at now: UInt64 = DispatchTime.now().uptimeNanoseconds) -> Snapshot {
        lock.withLock {
            let last = Int(now / UInt64(Self.sliceNS))
            let first = last - Self.capacity + 1
            var masks = (first...last).map { tick -> Int in
                guard tick >= 0 else { return 0 }
                let bucket = buckets[tick % Self.capacity]
                return bucket.tick == tick ? bucket.mask : 0
            }
            for (lane, start) in open.values where start <= now {
                let offset = max(0, Int(start / UInt64(Self.sliceNS)) - first)
                for i in offset..<Self.capacity { masks[i] |= lane.mask }
            }
            let remainingNS = UInt64(Self.sliceNS) - now % UInt64(Self.sliceNS)
            return Snapshot(masks: masks, rightEdge: Date().addingTimeInterval(Double(remainingNS) / 1e9))
        }
    }
}

import AppKit
import OpenSkydiveCore

/// Samples a bounded trace for drawing; no UI work runs on audio or screen capture callbacks.
@MainActor
final class ActivityTimelineView: NSView {
    private let lanes = ActivityLane.allCases
    private let labelWidth: CGFloat = 100
    private let rowHeight: CGFloat = 15
    private let top: CGFloat = 3
    private var sample = ActivityTimeline.shared.snapshot()
    private var refreshTimer: Timer?
    private var selected: Int?
    var frozen = false {
        didSet {
            if !frozen { selected = nil; refresh() }
            needsDisplay = true
        }
    }
    var onInspect: ((String) -> Void)?
    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: top + CGFloat(lanes.count) * rowHeight + 17) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refreshTimer?.invalidate()
        refreshTimer = nil
        guard window != nil else { return }
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.frozen, self.window?.isVisible == true else { return }
                self.refresh()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func refresh() {
        sample = ActivityTimeline.shared.snapshot()
        needsDisplay = true
    }

    private var plotWidth: CGFloat { max(1, bounds.width - labelWidth - 2) }
    private var cellWidth: CGFloat { plotWidth / CGFloat(sample.masks.count) }

    override func draw(_ dirtyRect: NSRect) {
        let textStyle: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10), .foregroundColor: NSColor.labelColor]
        let tickStyle: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor]
        for (index, lane) in lanes.enumerated() {
            let y = top + CGFloat(index) * rowHeight
            (lane.title as NSString).draw(at: CGPoint(x: 0, y: y), withAttributes: textStyle)
            NSColor.quaternaryLabelColor.setFill()
            NSRect(x: labelWidth, y: y + 2, width: plotWidth, height: 9).fill()
            let color: NSColor
            switch lane {
            case .modelLoad, .localDecode, .cloudTranscript: color = .systemTeal
            case .screenPrefetch, .screenshot, .accessibility: color = .systemBlue
            case .apiWarmup, .apiWait, .apiStream: color = .systemOrange
            case .action: color = .systemPurple
            }
            color.setFill()
            for (i, mask) in sample.masks.enumerated() where mask & lane.mask != 0 {
                NSRect(x: labelWidth + CGFloat(i) * cellWidth, y: y + 2, width: max(1, cellWidth - 0.5), height: 9).fill()
            }
        }
        let bottom = top + CGFloat(lanes.count) * rowHeight
        for tick in 0...3 {
            let x = labelWidth + CGFloat(tick) * plotWidth / 3
            NSColor.separatorColor.setFill()
            NSRect(x: x - 0.5, y: top, width: 1, height: bottom - top).fill()
            let title = (tick == 3 ? "0 s" : "−\((3 - tick) * 10) s") as NSString
            title.draw(at: CGPoint(x: min(x, bounds.width - title.size(withAttributes: tickStyle).width), y: bottom), withAttributes: tickStyle)
        }
        if let selected {
            NSColor.labelColor.setStroke()
            NSBezierPath(rect: NSRect(x: labelWidth + CGFloat(selected) * cellWidth, y: top, width: cellWidth, height: bottom - top)).stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard point.x >= labelWidth, point.x < labelWidth + plotWidth else { return }
        frozen = true
        let index = min(sample.masks.count - 1, Int((point.x - labelWidth) / cellWidth))
        selected = index
        let ago = Double(sample.masks.count - index) * Double(ActivityTimeline.sliceNS) / 1e9
        let names = lanes.filter { sample.masks[index] & $0.mask != 0 }.map(\.title)
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        let start = sample.rightEdge.addingTimeInterval(-ago)
        let end = start.addingTimeInterval(Double(ActivityTimeline.sliceNS) / 1e9)
        let activity = names.isEmpty ? "无活动" : names.joined(separator: "、")
        onInspect?("\(formatter.string(from: start)) – \(formatter.string(from: end)) · \(activity)")
        needsDisplay = true
    }
}

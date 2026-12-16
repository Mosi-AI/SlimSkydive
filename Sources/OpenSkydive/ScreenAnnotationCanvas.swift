import AppKit
import OpenSkydiveCore

/// A separate click-through canvas lets the virtual cursor move without carrying annotations to another screen.
@MainActor
final class ScreenAnnotationCanvas {
    private var panel: OverlayCanvasPanel?
    private let canvas = AnnotationView()
    private var displayID: CGDirectDisplayID?

    func handle(_ event: ScreenAnnotationEvent) {
        switch event {
        case .clear:
            canvas.marks.removeAll()
            panel?.orderOut(nil)
            displayID = nil
        case .draw(let annotation, let targetDisplay, let mapper):
            let key = NSDeviceDescriptionKey("NSScreenNumber")
            guard CGDisplayBounds(targetDisplay) == mapper.cgDisplayBounds,
                  let screen = NSScreen.screens.first(where: {
                      ($0.deviceDescription[key] as? NSNumber)?.uint32Value == targetDisplay
                  }) else {
                handle(.clear)
                return
            }

            if displayID != targetDisplay || panel?.frame != screen.frame {
                canvas.marks.removeAll()
                displayID = targetDisplay
            }
            if panel == nil {
                let window = OverlayCanvasPanel(frame: screen.frame)
                window.level = .floating
                window.contentView = canvas
                panel = window
            }
            panel?.setFrame(screen.frame, display: false)
            canvas.frame = NSRect(origin: .zero, size: screen.frame.size)

            let bounds = mapper.cgDisplayBounds
            func localPoint(_ point: CGPoint) -> CGPoint {
                let global = mapper.toScreenPoint(normX: point.x, normY: point.y)
                return CGPoint(x: global.x - bounds.minX, y: global.y - bounds.minY)
            }
            canvas.add(annotation, from: localPoint(annotation.start), to: localPoint(annotation.end))
            if panel?.isVisible == false { panel?.orderFrontRegardless() }
        }
    }
}

@MainActor
private final class AnnotationView: NSView {
    private static let textPadding = CGSize(width: 9, height: 4)
    private static let textDrawingOptions: NSString.DrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]

    struct Mark {
        let annotation: ScreenAnnotation
        let start: CGPoint
        let end: CGPoint
    }

    var marks: [Mark] = [] {
        didSet { needsDisplay = true }
    }

    override var isFlipped: Bool { true }

    func add(_ annotation: ScreenAnnotation, from start: CGPoint, to end: CGPoint) {
        if marks.count >= 12 { marks.removeFirst() }
        marks.append(Mark(annotation: annotation, start: start, end: end))
    }

    override func draw(_ dirtyRect: NSRect) {
        for mark in marks {
            let area = CGRect(
                x: min(mark.start.x, mark.end.x),
                y: min(mark.start.y, mark.end.y),
                width: abs(mark.end.x - mark.start.x),
                height: abs(mark.end.y - mark.start.y)
            )
            let path: NSBezierPath
            switch mark.annotation.shape {
            case .box:
                path = NSBezierPath(roundedRect: area, xRadius: min(6, area.width / 2), yRadius: min(6, area.height / 2))
            case .circle:
                path = NSBezierPath(ovalIn: area)
            case .arrow:
                path = Self.arrow(from: mark.start, to: mark.end)
            }

            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            NSColor.black.withAlphaComponent(0.8).setStroke()
            path.lineWidth = 6
            path.stroke()
            NSColor(calibratedRed: 1, green: 0.76, blue: 0.24, alpha: 1).setStroke()
            path.lineWidth = 3
            path.stroke()
            drawLabel(mark.annotation, near: area)
        }
    }

    private static func arrow(from start: CGPoint, to end: CGPoint) -> NSBezierPath {
        let delta = CGPoint(x: end.x - start.x, y: end.y - start.y)
        let length = hypot(delta.x, delta.y)
        guard length >= 1 else {
            return NSBezierPath(ovalIn: CGRect(x: end.x - 2, y: end.y - 2, width: 4, height: 4))
        }
        let headLength = min(18, length * 0.4)
        let dx = delta.x * headLength / length
        let dy = delta.y * headLength / length
        let path = NSBezierPath()
        path.move(to: start)
        path.line(to: end)
        path.move(to: CGPoint(x: end.x - dx + dy * 0.55, y: end.y - dy - dx * 0.55))
        path.line(to: end)
        path.line(to: CGPoint(x: end.x - dx - dy * 0.55, y: end.y - dy + dx * 0.55))
        return path
    }

    private func drawLabel(_ annotation: ScreenAnnotation, near area: CGRect) {
        guard !annotation.label.isEmpty, bounds.width > 36 else { return }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        let text = NSAttributedString(string: annotation.label, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: style
        ])
        let pill = labelFrame(for: text, annotation: annotation, near: area)
        NSColor(calibratedWhite: 0.12, alpha: 0.94).setFill()
        NSBezierPath(roundedRect: pill, xRadius: 6, yRadius: 6).fill()
        text.draw(with: pill.insetBy(dx: Self.textPadding.width, dy: Self.textPadding.height),
                  options: Self.textDrawingOptions.union(.truncatesLastVisibleLine))
    }

    private func labelFrame(for text: NSAttributedString, annotation: ScreenAnnotation, near area: CGRect) -> CGRect {
        let available = bounds.insetBy(dx: 8, dy: 8)
        let horizontalPadding = 2 * Self.textPadding.width
        let verticalPadding = 2 * Self.textPadding.height
        let preferredTextWidth = max(1, ceil(text.size().width))
        func measure(maxWidth: CGFloat) -> CGSize {
            let textWidth = min(preferredTextWidth, maxWidth - horizontalPadding)
            let measured = text.boundingRect(
                with: CGSize(width: textWidth, height: .greatestFiniteMagnitude), options: Self.textDrawingOptions
            )
            return CGSize(width: textWidth + horizontalPadding, height: ceil(measured.height) + verticalPadding)
        }

        if annotation.labelPlacement == .inside {
            // Fit the entire label inside an ellipse, including its corners.
            let ellipseInset = annotation.shape == .circle ? (1 - sqrt(0.5)) / 2 : 0
            let interior = area
                .insetBy(dx: area.width * ellipseInset + 5, dy: area.height * ellipseInset + 5)
                .intersection(available)
            if interior.width >= 36 {
                let size = measure(maxWidth: interior.width)
                if size.height <= interior.height {
                    return CGRect(x: interior.midX - size.width / 2, y: interior.midY - size.height / 2,
                                  width: size.width, height: size.height)
                }
            }
        }

        var size = measure(maxWidth: min(360, available.width))
        if size.height > available.height {
            size = measure(maxWidth: available.width)
        }
        size.height = min(size.height, available.height)
        var x = min(max(area.minX, available.minX), available.maxX - size.width)
        let above = area.minY - size.height - 6
        var y = above >= available.minY ? above : area.maxY + 6
        if y + size.height > available.maxY {
            let right = area.maxX + 6
            let left = area.minX - size.width - 6
            if right + size.width <= available.maxX {
                x = right
                y = area.minY
            } else if left >= available.minX {
                x = left
                y = area.minY
            }
        }
        return CGRect(x: x, y: min(max(y, available.minY), available.maxY - size.height),
                      width: size.width, height: size.height)
    }
}

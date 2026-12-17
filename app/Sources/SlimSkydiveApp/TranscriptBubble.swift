import AppKit
import SwiftUI
import Combine
import SlimSkydiveKit

struct VoiceText: Equatable {
    let text: String
    let final: Bool
}

struct TranscriptBubble: View {
    let line: VoiceText
    var pointsLeft = true

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "waveform")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color(nsColor: NSColor(hex: 0x90C9FF)))
                .symbolEffect(.variableColor.iterative, isActive: !line.final)
                .accessibilityHidden(true)
            Text(line.text)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(line.final ? 1 : 0.83))
                .lineLimit(3)
                .truncationMode(.head)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 9)
        .background {
            let shape = RoundedRectangle(cornerRadius: 15, style: .continuous)
            let navy = Color(nsColor: NSColor(hex: 0x10295B))
            shape.fill(navy)
                .overlay(shape.strokeBorder(.white.opacity(0.16)))
                .overlay(alignment: pointsLeft ? .leading : .trailing) {
                    RoundedRectangle(cornerRadius: 2)
                        .fill(navy).frame(width: 11, height: 11)
                        .rotationEffect(.degrees(45))
                        .offset(x: pointsLeft ? -4 : 4)
                }
                .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
    }
}

/// The transcript is a click-through child so its transparent area never blocks the page.
@MainActor
final class TranscriptController: NSObject {
    private weak var plane: NSPanel?
    private let toggle = NSButton()
    private let panel = FloatingBarPanel(contentRect: .zero)
    private var subscriptions = Set<AnyCancellable>()
    private var line: VoiceText?
    private var onRight = true
    private var expanded = UserDefaults.standard.object(forKey: "slim.showTranscript") as? Bool ?? true

    init(plane: NSPanel, vm: SlimSkydiveViewModel) {
        self.plane = plane
        super.init()
        toggle.frame = NSRect(x: 74, y: 35, width: 26, height: 26)
        toggle.isBordered = false
        toggle.focusRingType = .none
        toggle.imagePosition = .imageOnly
        toggle.target = self
        toggle.action = #selector(toggleVisibility)
        plane.contentView?.addSubview(toggle)
        panel.ignoresMouseEvents = true
        panel.sharingType = .none
        updateButton()
        vm.$voiceText.removeDuplicates().sink { [weak self] text in
            self?.line = text
            self?.updateBubble()
        }.store(in: &subscriptions)
        for event in [NSWindow.didMoveNotification, NSWindow.didChangeScreenNotification] {
            NotificationCenter.default.publisher(for: event, object: plane)
                .sink { [weak self] _ in self?.positionBubble() }
                .store(in: &subscriptions)
        }
    }

    private func updateButton() {
        let title = expanded ? "Hide transcript" : "Show transcript"
        let symbol = expanded ? "chevron.left" : "chevron.right"
        toggle.toolTip = title
        toggle.setAccessibilityLabel(title)
        toggle.image = NSImage(size: NSSize(width: 22, height: 22), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            NSColor(hex: 0x174CC5).setFill()
            circle.fill()
            NSColor.white.withAlphaComponent(0.8).setStroke()
            circle.lineWidth = 1
            circle.stroke()
            let config = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold)
                .applying(.init(paletteColors: [.white]))
            if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(config) {
                icon.draw(at: NSPoint(x: (22 - icon.size.width) / 2, y: (22 - icon.size.height) / 2),
                          from: .zero, operation: .sourceOver, fraction: 1)
            }
            return true
        }
    }

    @objc private func toggleVisibility() {
        expanded.toggle()
        UserDefaults.standard.set(expanded, forKey: "slim.showTranscript")
        updateButton()
        updateBubble()
    }

    func updateBubble() {
        guard let plane, plane.isVisible, expanded, let line else {
            panel.parent?.removeChildWindow(panel)
            panel.orderOut(nil)
            return
        }
        let host = NSHostingView(rootView: TranscriptBubble(line: line).fixedSize())
        let natural = host.intrinsicContentSize
        let width = min(308, ceil(natural.width))
        onRight = plane.frame.maxX + width <= (plane.screen?.visibleFrame.maxX ?? .infinity)
        let view = NSHostingView(rootView: TranscriptBubble(line: line, pointsLeft: onRight)
            .frame(width: width).fixedSize(horizontal: false, vertical: true))
        let size = NSSize(width: width, height: ceil(view.intrinsicContentSize.height))
        view.sizingOptions = []
        view.frame = NSRect(origin: .zero, size: size)
        panel.contentView = view
        panel.setContentSize(size)
        positionBubble()
        if panel.parent == nil { plane.addChildWindow(panel, ordered: .above) }
        panel.orderFrontRegardless()
    }

    private func positionBubble() {
        guard let plane, expanded, line != nil, panel.contentView != nil else { return }
        guard let area = plane.screen?.visibleFrame else { return }
        let size = panel.frame.size
        if onRight != (plane.frame.maxX + size.width <= area.maxX) {
            updateBubble()
            return
        }
        let x = onRight ? plane.frame.maxX : plane.frame.minX + 19 - size.width
        let y = plane.frame.minY + 48 - size.height / 2
        panel.setFrameOrigin(NSPoint(x: max(area.minX, x),
                                     y: min(max(area.minY, y), area.maxY - size.height)))
    }
}

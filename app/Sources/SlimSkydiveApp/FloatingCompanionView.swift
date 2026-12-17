import AppKit
import SlimSkydiveKit
import SwiftUI

// MARK: - Flight palette

enum MSDesign {
    static func adaptive(_ lightHex: UInt32, _ darkHex: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1) -> Color {
        Color(nsColor: NSColor(name: nil) { app in
            let isDark = app.bestMatch(from: [.darkAqua, .vibrantDark, .accessibilityHighContrastDarkAqua]) != nil
            return isDark ? NSColor(hex: darkHex, alpha: darkAlpha) : NSColor(hex: lightHex, alpha: lightAlpha)
        })
    }

    static let blue = adaptive(0x1428A0, 0x95B8FF)
    static let sky = adaptive(0x1459DA, 0x74B9FF)
    static let solid = Color(nsColor: NSColor(hex: 0x163FC3))
    static let surface = adaptive(0xFBFDFF, 0x111C35)
    static let inset = adaptive(0xEDF2FC, 0x1D2D4D)
    static let ink = adaptive(0x172B54, 0xE1EBFF)
    static let muted = adaptive(0x586B89, 0xAABDDD)
    static let rule = adaptive(0xD5DFF0, 0x334665)
    static let emerald = adaptive(0x087A66, 0x5BD7BD)
    static let amber = adaptive(0x935208, 0xFFC06A)
    static let rose = adaptive(0xBC344E, 0xFE90A4)
    static let shadow = adaptive(0x09245D, 0x00050F, lightAlpha: 0.18, darkAlpha: 0.42)
}

struct FlightMark: View {
    var size: CGFloat
    @Environment(\.colorScheme) private var scheme
    static let image: NSImage = {
        if let url = Bundle.main.url(forResource: "BrandMark", withExtension: "png"),
           let mark = NSImage(contentsOf: url) { return mark }
        return NSImage(systemSymbolName: "paperplane.fill", accessibilityDescription: nil)!
    }()
    var body: some View {
        Image(nsImage: Self.image)
            .resizable().interpolation(.high).scaledToFit()
            .padding(scheme == .dark ? size * 0.07 : 0)
            .frame(width: size, height: size)
            .background(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
                .fill(scheme == .dark ? Color.white : Color.clear))
            .accessibilityHidden(true)
    }
}

struct FlightSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: 8)
            ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                Capsule()
                    .fill(configuration.isOn ? MSDesign.solid : Color.primary.opacity(0.16))
                    .frame(width: 34, height: 19)
                Circle()
                    .fill(.white)
                    .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                    .frame(width: 15, height: 15)
                    .padding(.horizontal, 2)
            }
            .animation(.spring(response: 0.22, dampingFraction: 0.82), value: configuration.isOn)
            .onTapGesture { configuration.isOn.toggle() }
        }
    }
}

struct MSPrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(MSDesign.solid)
                    .opacity(configuration.isPressed ? 0.82 : 1.0)
            )
    }
}

struct MSSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.primary)
            .padding(.horizontal, 11)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.primary.opacity(0.14), lineWidth: 0.8)
            )
    }
}

// MARK: - Floating voice status

struct PlaneIndicator: View {
    static let size = CGSize(width: 96, height: 78)
    let label: String
    let paused: Bool
    let speaking: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 3) {
            Image(nsImage: FlightMark.image)
                .resizable().interpolation(.high).scaledToFit()
                .frame(width: 44, height: 44)
                .saturation(paused ? 0.22 : 1)
                .shadow(color: .white.opacity(0.72), radius: 1)
                .shadow(color: Color.black.opacity(0.26), radius: 3, y: 2)
                .offset(y: speaking && !reduceMotion ? -2 : 0)
                .animation(.easeOut(duration: 0.18), value: speaking)
            Text(label)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.88)
                .shadow(color: .black, radius: 1)
                .shadow(color: .black.opacity(0.85), radius: 2, y: 1)
        }
        .frame(width: Self.size.width, height: Self.size.height)
    }
}

struct FloatingCompanionView: View {
    @ObservedObject var vm: SlimSkydiveViewModel

    private var status: String {
        switch vm.connection {
        case .connecting: return "Connecting"
        case .offline: return "Offline"
        case .unreachable: return "Retry"
        case .connected: break
        }
        if !vm.liveEnabled || vm.phase == .paused { return "Paused" }
        if vm.phase == .error { return "Error" }
        if vm.isSpeaking { return "Hearing" }
        if vm.phase == .working || vm.activeTask != nil {
            switch vm.phaseLabel.lowercased() {
            case "planning", "thinking": return "Planning"
            case "search", "recall": return "Search"
            case "tool", "bash": return "Tool"
            default: return "Action"
            }
        }
        return "Listening"
    }

    func activate() {
        if vm.connection == .offline || vm.connection == .unreachable {
            vm.bootAndConnect()
        } else if vm.connection == .connected {
            if vm.liveEnabled { vm.stopCurrentTask() }
            vm.toggleLive()
        }
    }

    var body: some View {
        PlaneIndicator(label: status, paused: !vm.liveEnabled || vm.connection != .connected,
                       speaking: vm.isSpeaking)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("SlimSkydive, " + status)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { activate() }
    }
}

/// Keep dragging independent of keyboard focus and distinguish a click from a move.
final class PlaneHost: NSHostingView<FloatingCompanionView> {
    private var origin: NSPoint?
    private var anchor = NSPoint.zero
    private var moved = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let parent = superview else { return self }
        let p = convert(point, from: parent)
        return bounds.contains(p) && ((isFlipped ? p.y > bounds.height - 25 : p.y < 25) || abs(p.x - bounds.midX) <= 25) ? self : nil
    }
    override func mouseDown(with event: NSEvent) {
        origin = window?.frame.origin
        anchor = NSEvent.mouseLocation
        moved = false
    }
    override func mouseDragged(with event: NSEvent) {
        guard let origin, let window else { return }
        let mouse = NSEvent.mouseLocation
        let dx = mouse.x - anchor.x, dy = mouse.y - anchor.y
        guard moved || hypot(dx, dy) > 3 else { return }
        moved = true
        var frame = window.frame
        frame.origin = NSPoint(x: origin.x + dx, y: origin.y + dy)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            let area = screen.visibleFrame
            frame.origin.x = min(max(frame.minX, area.minX), area.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, area.minY), area.maxY - frame.height)
        }
        window.setFrameOrigin(frame.origin)
    }
    override func mouseUp(with event: NSEvent) {
        if origin != nil && !moved { rootView.activate() }
        origin = nil
    }
}

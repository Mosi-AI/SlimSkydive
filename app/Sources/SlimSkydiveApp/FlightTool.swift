import SwiftUI

/// Two-tone tool glyphs on a common 24-unit grid. Keep the same outline in either appearance.
enum FlightTool: String {
    case ink = "Drawing & captions"
    case model = "API and model"
    case history = "Task history"
    case general = "General"
    case settings = "Settings"
    case more = "More"
}

struct FlightToolButton: View {
    let tool: FlightTool
    let active: Bool
    let hint: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            FlightGlyph(tool: tool, selected: active)
                .frame(width: 19, height: 19)
                .frame(width: 30, height: 32)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(active ? MSDesign.solid : (hovered ? MSDesign.inset : .clear)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(hint)
        .accessibilityLabel(tool.rawValue)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

struct FlightGlyph: View {
    let tool: FlightTool
    let selected: Bool

    var body: some View {
        let line = selected ? Color.white : MSDesign.blue
        if tool == .settings {
            Image(systemName: "gearshape").font(.system(size: 17, weight: .medium))
                .foregroundStyle(line)
        } else {
            glyphCanvas(line: line)
        }
    }

    private func glyphCanvas(line: Color) -> some View {
        let accent = selected ? Color(red: 0.62, green: 0.86, blue: 1) : MSDesign.sky
        let paper = selected ? MSDesign.solid : MSDesign.surface
        return Canvas { context, size in
            context.scaleBy(x: size.width / 24, y: size.height / 24)
            let stroke = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            func chain(_ points: [CGPoint], close: Bool = false) -> Path {
                Path { path in
                    path.addLines(points)
                    if close { path.closeSubpath() }
                }
            }
            func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: x-r, y: y-r, width: r*2, height: r*2))
            }
            switch tool {
            case .ink:
                // Fountain pen cut on a diagonal with a short ink trail.
                let nib = chain([CGPoint(x: 3, y: 18), CGPoint(x: 6, y: 7.5),
                                 CGPoint(x: 14, y: 5), CGPoint(x: 19, y: 10),
                                 CGPoint(x: 16, y: 16)], close: true)
                context.fill(nib, with: .color(accent.opacity(0.14)))
                context.stroke(nib, with: .color(line), style: stroke)
                context.stroke(chain([CGPoint(x: 4, y: 17.5), CGPoint(x: 10.5, y: 11)]),
                               with: .color(line), style: stroke)
                context.fill(circle(10.6, 11, 1.8), with: .color(line))
                context.stroke(chain([CGPoint(x: 16.7, y: 2.5), CGPoint(x: 21.5, y: 7.3)]),
                               with: .color(accent), style: stroke)
                context.stroke(chain([CGPoint(x: 9, y: 21), CGPoint(x: 21, y: 21)]),
                               with: .color(accent), style: stroke)
            case .model:
                // Three connected terminals.
                let ends = [CGPoint(x: 5, y: 15), CGPoint(x: 11, y: 5), CGPoint(x: 19, y: 16)]
                context.stroke(chain(ends, close: true), with: .color(line), style: stroke)
                for point in ends {
                    let node = circle(point.x, point.y, 3.2)
                    context.fill(node, with: .color(paper))
                    context.stroke(node, with: .color(line), style: stroke)
                }
                context.fill(circle(19, 16, 3.75), with: .color(accent))
            case .history:
                // A stack of flight records, with the current sheet on top.
                let sheet = chain([CGPoint(x: 2, y: 7.5), CGPoint(x: 12, y: 2.5),
                                   CGPoint(x: 22, y: 7.5), CGPoint(x: 12, y: 12.5)], close: true)
                context.fill(sheet, with: .color(accent.opacity(0.19)))
                context.stroke(sheet, with: .color(line), style: stroke)
                for y: CGFloat in [12, 16.5] {
                    let edge = chain([CGPoint(x: 2.5, y: y), CGPoint(x: 12, y: y+5), CGPoint(x: 21.5, y: y)])
                    context.stroke(edge, with: .color(y == 12 ? line : accent), style: stroke)
                }
            case .more:
                for x: CGFloat in [4.5, 12, 19.5] {
                    context.fill(circle(x, 12, 2.2), with: .color(line))
                }
            case .settings: break
            case .general:
                for (x, y) in [(CGFloat(15.5), CGFloat(7)), (8.5, 17)] {
                    context.stroke(chain([CGPoint(x: 2.5, y: y), CGPoint(x: 21.5, y: y)]),
                                   with: .color(line), style: stroke)
                    let knob = circle(x, y, 3.25)
                    context.fill(knob, with: .color(paper))
                    context.stroke(knob, with: .color(y == 7 ? accent : line), style: stroke)
                }
            }
        }
    }
}

struct FlightMenuRow: View {
    let tool: FlightTool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                FlightGlyph(tool: tool, selected: false).frame(width: 18, height: 18)
                Text(tool.rawValue).font(.system(size: 13, weight: .medium))
                    .foregroundStyle(MSDesign.ink)
                Spacer()
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 8).fill(hovered ? MSDesign.inset : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

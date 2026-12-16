import CoreGraphics
import Testing
@testable import OpenSkydiveCore

@Suite("Screen annotations")
struct ScreenAnnotationTests {
    @Test func drawsOnlyWhenACompleteAnnotationArrives() throws {
        var parser = StreamingDSLParser()
        #expect(parser.feed("box 120, 80, 260, 165 \"导").isEmpty)
        let mark = try #require(ScreenAnnotation(shape: .box, start: CGPoint(x: 120, y: 80),
                                                end: CGPoint(x: 260, y: 165), label: "导出"))
        #expect(parser.feed("出\"\nclear_annotations\n") == [.annotate(mark), .clearAnnotations])
        #expect(StreamingDSLParser.parseCompleteLine("circle 80,90,130,150") != nil)
        #expect(StreamingDSLParser.parseCompleteLine("arrow 800,440,750,390 \"返回\"") != nil)
    }

    @Test func rejectsMalformedOrOutOfBoundsAnnotations() {
        for line in ["box 0,0,100,100 \"unfinished", "circle 0,0,1,inf", "box 4,5,4,9",
                     "arrow 50,50,50,50", "arrow -1,25,30,40", "box 0,0,1001,1",
                     "clear_annotations 1"] {
            #expect(StreamingDSLParser.parseCompleteLine(line) == nil)
        }
    }

    @Test func placesExplicitTextInsideBoxesAndCircles() {
        for (verb, shape) in [("box", ScreenAnnotation.Shape.box), ("circle", .circle)] {
            guard case .annotate(let mark) = StreamingDSLParser.parseCompleteLine("\(verb) 10,20,300,400 inside \"点击这里\"") else {
                Issue.record("Expected an annotation for \(verb)")
                continue
            }
            #expect(mark.shape == shape)
            #expect(mark.labelPlacement == .inside)
            #expect(mark.label == "点击这里")
        }
        #expect(StreamingDSLParser.parseCompleteLine("box 10,20,300,400 inside") == nil)
        #expect(StreamingDSLParser.parseCompleteLine("arrow 10,20,300,400 inside \"点击这里\"") == nil)
    }

    @Test func annotationPreservesLongTextAndDecodesLineBreaks() {
        let secondLine = String(repeating: "请选择透明背景和正确的导出格式。", count: 8)
        let command = "box 10,20,300,400 inside \"打开导出菜单\\n\(secondLine)\"\n"
        var parser = StreamingDSLParser()
        guard case .annotate(let mark)? = parser.feed(command).first else {
            Issue.record("Expected a multiline annotation")
            return
        }
        #expect(mark.label == "打开导出菜单\n\(secondLine)")
    }

    @Test func streamsQuotedLabelsAcrossRealLineBreaksWithoutExecutingTheContents() {
        var parser = StreamingDSLParser()
        #expect(parser.feed("box 10,20,300,400 inside \"第一行\r\n").isEmpty)
        #expect(parser.feed("click 150,150\n第二行 ").isEmpty)
        let tail = #"\"导出\" C:\\notes"# + "\"\r\nask 选择下一步\r\n"
        let actions = parser.feed(tail)
        guard case .annotate(let mark)? = actions.first else {
            Issue.record("Expected the entire quoted label")
            return
        }
        #expect(mark.label == "第一行\nclick 150,150\n第二行 \"导出\" C:\\notes")
        #expect(Array(actions.dropFirst()) == [.ask(question: "选择下一步")])
    }

    @Test func incompleteAnnotationDropsQuotedContentAtEndOfStream() {
        var parser = StreamingDSLParser()
        #expect(parser.feed("circle 10,20,300,400 inside \"第一行\nclick\n").isEmpty)
        #expect(parser.finish().isEmpty)
    }

    @Test func guidanceAllowsAnnotationsButRejectsDesktopInput() throws {
        let drawing = try #require(StreamingDSLParser.parseCompleteLine("box 10,20,30,40"))
        let allowed: [DSLAction] = [drawing, .clearAnnotations, .selectDisplay(2), .inspect(),
                                    .ask(question: "点击框内按钮"), .done(summary: "完成")]
        let disallowed: [DSLAction] = [.click(x: 40, y: 50, button: .left, count: 1), .typeDelta("x"),
                                       .pressKey("return"), .hotkey(["cmd", "q"]), .openApp("Finder"),
                                       .scroll(dy: -600, dx: 0), .dragTo(x: 300, y: 400)]
        #expect(allowed.allSatisfy { AgentTaskMode.guide.allows($0) })
        #expect(disallowed.allSatisfy { !AgentTaskMode.guide.allows($0) })
        #expect(disallowed.allSatisfy { AgentTaskMode.control.allows($0) })
    }
}

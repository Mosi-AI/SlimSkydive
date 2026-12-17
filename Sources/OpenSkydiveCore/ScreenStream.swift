import AppKit
import CoreGraphics
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
@preconcurrency import ScreenCaptureKit
import UniformTypeIdentifiers

public struct CapturedFrame: Sendable {
    public let jpegData: Data
    public let displayID: CGDirectDisplayID
    public let imageWidth: Int
    public let imageHeight: Int
    public let mapper: CoordinateMapper
    public let cursorNormalized: (x: Int, y: Int)
    public let captureTimestampMs: UInt64
    public let encodeDurationMs: Double
}

public enum ScreenStreamError: LocalizedError {
    case noDisplayFound
    case screenRecordingPermissionDenied
    case frameUnavailable
    case jpegEncodingFailed

    public var errorDescription: String? {
        switch self {
        case .noDisplayFound:
            return "未找到可用显示器。"
        case .screenRecordingPermissionDenied:
            return "缺少屏幕录制权限（Screen Recording），请在 系统设置 -> 隐私与安全性 -> 屏幕与系统音频录制 中授权。"
        case .frameUnavailable:
            return "当前尚未采集到屏幕画面帧。"
        case .jpegEncodingFailed:
            return "JPEG 屏幕帧编码失败。"
        }
    }
}

/// Resident ScreenCaptureKit stream keeping the latest CVPixelBuffer in memory for 0ms capture latency.
/// Excludes OpenSkydive's own windows so the floating UI is invisible to the model.
public final class ScreenStream: NSObject, @unchecked Sendable {
    private final class FrameSlot {
        var pixelBuffer: CVPixelBuffer?
        var timestampMs: UInt64 = 0
        var displayID: CGDirectDisplayID = CGMainDisplayID()
        var displayBounds: CGRect = CGDisplayBounds(CGMainDisplayID())
    }

    private let lock = NSLock()
    private let slot = FrameSlot()
    private let sampleQueue = DispatchQueue(label: "dev.openskydive.screenstream", qos: .userInteractive)
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    private var stream: SCStream?
    private var startInFlightTask: Task<Void, Error>?
    private var activeFilter: SCContentFilter?
    private var activeStreamConfig: SCStreamConfiguration?
    /// Explicit display locked by the user's summon screen (only updated when `open <App>` opens a window on another display).
    private var lockedDisplayID: CGDirectDisplayID?
    private let maxDimension: Int
    private let jpegQuality: Double
    private let fps: Int

    public init(maxDimension: Int = 1280, jpegQuality: Double = 0.62, fps: Int = 10) {
        self.maxDimension = maxDimension
        self.jpegQuality = jpegQuality
        self.fps = fps
        super.init()
    }

    public var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return stream != nil
    }

    /// Starts the background resident SCStream on the active target display (or `preferredDisplayID`).
    public func start(preferredDisplayID: CGDirectDisplayID? = nil) async throws {
        let task: Task<Void, Error>? = lock.withLock {
            guard stream == nil else { return nil }
            if let startInFlightTask { return startInFlightTask }
            let task = Task<Void, Error> {
                defer {
                    self.lock.withLock { self.startInFlightTask = nil }
                }
                try await self.performStart(preferredDisplayID: preferredDisplayID)
            }
            startInFlightTask = task
            return task
        }
        try await task?.value
    }

    public func setLockedDisplayID(_ displayID: CGDirectDisplayID?) {
        lock.withLock {
            lockedDisplayID = displayID
        }
    }

    public func currentLockedDisplayID() -> CGDirectDisplayID? {
        lock.withLock { lockedDisplayID }
    }

    /// Finds the topmost normal application window (`layer == 0`) on `displayID` and activates that app,
    /// so submitting from the floating box on Monitor B focuses the app you're looking at on Monitor B
    /// (never yanking focus back to Terminal on Monitor A!).
    @MainActor
    public static func activateTopWindowOnDisplay(_ displayID: CGDirectDisplayID) {
        let displayBounds = CGDisplayBounds(displayID)
        if let top = AccessibilityInspector.topmostWindow(in: displayBounds),
           let app = NSRunningApplication(processIdentifier: top.pid),
           !app.isTerminated {
            DiagnosticLog.info("Activating & raising main window app '\(app.localizedName ?? "?")' (pid=\(top.pid)) on display \(displayID)")
            app.activate()
            AccessibilityInspector.raiseTopWindowOnDisplay(displayBounds)
        }
    }

    /// Returns the display ID hosting `pid`'s primary normal window, if visible on screen.
    public static func displayID(forPID pid: pid_t) -> CGDirectDisplayID? {
        guard let winList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        var bestRect: CGRect?
        var bestArea: CGFloat = 0
        for win in winList {
            guard let ownerPID = win[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID == pid,
                  let layer = win[kCGWindowLayer as String] as? Int,
                  layer == 0,
                  let boundsDict = win[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict),
                  rect.width >= 120, rect.height >= 120 else {
                continue
            }
            let area = rect.width * rect.height
            if area > bestArea {
                bestArea = area
                bestRect = rect
            }
        }
        if let winRect = bestRect {
            let center = CGPoint(x: winRect.midX, y: winRect.midY)
            var displayCount: UInt32 = 0
            var matchedDisplay = CGMainDisplayID()
            if CGGetDisplaysWithPoint(center, 1, &matchedDisplay, &displayCount) == .success, displayCount > 0 {
                return matchedDisplay
            }
        }
        return nil
    }

    /// Returns the display ID hosting the frontmost application's primary window, if found.
    public static func displayIDOfFrontmostAppWindow() -> CGDirectDisplayID? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              frontApp.processIdentifier != ownPID else {
            return nil
        }
        return displayID(forPID: frontApp.processIdentifier)
    }

    public func effectiveTargetDisplayID() -> CGDirectDisplayID {
        if let locked = currentLockedDisplayID() {
            return locked
        }
        return Self.activeTargetDisplayID()
    }
    /// Determines which display should be captured when no explicit display lock is set:
    /// 2) Falling back to the display containing the current mouse pointer, or `CGMainDisplayID()`.
    public static func activeTargetDisplayID() -> CGDirectDisplayID {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let frontApp = NSWorkspace.shared.frontmostApplication,
           frontApp.processIdentifier != ownPID,
           let winList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            var bestRect: CGRect?
            var bestArea: CGFloat = 0
            for win in winList {
                guard let ownerPID = win[kCGWindowOwnerPID as String] as? pid_t,
                      ownerPID == frontApp.processIdentifier,
                      let layer = win[kCGWindowLayer as String] as? Int,
                      layer == 0,
                      let boundsDict = win[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: boundsDict),
                      rect.width >= 120, rect.height >= 120 else {
                    continue
                }
                let area = rect.width * rect.height
                if area > bestArea {
                    bestArea = area
                    bestRect = rect
                }
            }
            if let winRect = bestRect {
                let center = CGPoint(x: winRect.midX, y: winRect.midY)
                var displayCount: UInt32 = 0
                var matchedDisplay = CGMainDisplayID()
                if CGGetDisplaysWithPoint(center, 1, &matchedDisplay, &displayCount) == .success, displayCount > 0 {
                    return matchedDisplay
                }
            }
        }

        let currentMouse = CGEvent(source: nil)?.location ?? .zero
        var displayCount: UInt32 = 0
        var mouseDisplay = CGMainDisplayID()
        if CGGetDisplaysWithPoint(currentMouse, 1, &mouseDisplay, &displayCount) == .success, displayCount > 0 {
            return mouseDisplay
        }
        return CGMainDisplayID()
    }

    private func performStart(preferredDisplayID: CGDirectDisplayID? = nil) async throws {
        if isRunning { return }

        if !CGPreflightScreenCaptureAccess() {
            DiagnosticLog.info("Screen Recording permission not yet granted; calling CGRequestScreenCaptureAccess()")
            _ = CGRequestScreenCaptureAccess()
            throw ScreenStreamError.screenRecordingPermissionDenied
        }

        let shareable: SCShareableContent
        do {
            shareable = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            DiagnosticLog.info("SCShareableContent failed: \(error.localizedDescription)")
            throw ScreenStreamError.screenRecordingPermissionDenied
        }

        let desiredID = preferredDisplayID ?? effectiveTargetDisplayID()
        let targetDisplay = shareable.displays.first(where: { $0.displayID == desiredID })
            ?? shareable.displays.first

        guard let display = targetDisplay else {
            throw ScreenStreamError.noDisplayFound
        }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let excludedApps = shareable.applications.filter { $0.processID == ownPID }
        let filter = SCContentFilter(display: display, excludingApplications: excludedApps, exceptingWindows: [])

        let bounds = CGDisplayBounds(display.displayID)
        let scaleFactor = Self.scaledDimensions(
            width: max(1, Int(bounds.width)),
            height: max(1, Int(bounds.height)),
            maxDimension: maxDimension
        )

        let config = SCStreamConfiguration()
        config.width = scaleFactor.width
        config.height = scaleFactor.height
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, fps)))
        config.queueDepth = 3
        config.pixelFormat = kCVPixelFormatType_32BGRA
        // We composite a crisp high-contrast cursor ourselves right at snapshot time
        config.showsCursor = false

        let newStream = SCStream(filter: filter, configuration: config, delegate: self)
        try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        try await newStream.startCapture()

        lock.withLock {
            self.stream = newStream
            self.activeFilter = filter
            self.activeStreamConfig = config
            self.slot.pixelBuffer = nil
            self.slot.timestampMs = 0
            self.slot.displayID = display.displayID
            self.slot.displayBounds = bounds
        }
        DiagnosticLog.info("ScreenStream started (\(scaleFactor.width)x\(scaleFactor.height) @ \(fps)fps)")
    }

    public func stop() async {
        let existing: SCStream? = lock.withLock {
            let s = stream
            stream = nil
            activeFilter = nil
            activeStreamConfig = nil
            slot.pixelBuffer = nil
            return s
        }
        if let existing {
            try? await existing.stopCapture()
        }
    }

    /// Grabs the latest resident frame (0ms capture wait) on the active target display,
    /// hot-switching displays automatically if the frontmost app opened on another monitor!
    public func snapshotJPEG(
        maxDimensionOverride: Int? = nil,
        qualityOverride: Double? = nil,
        virtualCursorPoint: CGPoint? = nil
    ) async throws -> CapturedFrame {
        let trace = ActivityTimeline.shared.begin(.screenshot)
        defer { ActivityTimeline.shared.end(trace) }
        let desiredDisplayID = effectiveTargetDisplayID()
        // An in-flight warm-up may have started on another screen before the user chose a target.
        try await start(preferredDisplayID: desiredDisplayID)
        try Task.checkCancellation()
        let currentDisplay: (id: CGDirectDisplayID, bounds: CGRect)? = lock.withLock {
            stream != nil ? (slot.displayID, slot.displayBounds) : nil
        }

        if let currentDisplay,
           CGDisplayIsActive(desiredDisplayID) != 0,
           currentDisplay.id != desiredDisplayID || currentDisplay.bounds != CGDisplayBounds(desiredDisplayID) {
            DiagnosticLog.info("ScreenStream target changed to display \(desiredDisplayID); restarting capture")
            await stop()
            try Task.checkCancellation()
            try await start(preferredDisplayID: desiredDisplayID)
        }

        let encodeStart = ContinuousClock.now

        let (pixelBufferOpt, captureTs, displayID, bounds, filterOpt, configOpt): (
            CVPixelBuffer?, UInt64, CGDirectDisplayID, CGRect, SCContentFilter?, SCStreamConfiguration?
        ) = lock.withLock {
            (slot.pixelBuffer, slot.timestampMs, slot.displayID, slot.displayBounds, activeFilter, activeStreamConfig)
        }
        if CGDisplayIsActive(desiredDisplayID) != 0,
           displayID != desiredDisplayID || bounds != CGDisplayBounds(desiredDisplayID) {
            throw ScreenStreamError.frameUnavailable
        }

        let mapper = CoordinateMapper(cgDisplayBounds: bounds)
        let effectiveCursorPos: CGPoint = {
            if let vp = virtualCursorPoint, bounds.contains(vp) {
                return vp
            }
            let sysMouse = CGEvent(source: nil)?.location ?? CGPoint(x: bounds.midX, y: bounds.midY)
            return bounds.contains(sysMouse) ? sysMouse : CGPoint(x: bounds.midX, y: bounds.midY)
        }()
        let cursorNorm = mapper.toNormalized(screenPoint: effectiveCursorPos)

        let baseCGImage: CGImage
        let finalTimestampMs: UInt64

        if let pb = pixelBufferOpt {
            let ciImage = CIImage(cvPixelBuffer: pb)
            let rect = CGRect(
                x: 0,
                y: 0,
                width: CVPixelBufferGetWidth(pb),
                height: CVPixelBufferGetHeight(pb)
            )
            guard let cg = ciContext.createCGImage(ciImage, from: rect) else {
                throw ScreenStreamError.frameUnavailable
            }
            baseCGImage = cg
            finalTimestampMs = captureTs
        } else if let filter = filterOpt, let config = configOpt {
            // Stream just started a few ms ago and hasn't delivered frame #1 yet — grab instant one-shot
            baseCGImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            finalTimestampMs = Self.nowMs()
        } else {
            throw ScreenStreamError.frameUnavailable
        }

        let width: Int
        let height: Int
        let targetCGImage: CGImage
        if let maxOverride = maxDimensionOverride,
           max(baseCGImage.width, baseCGImage.height) > maxOverride {
            let scaled = Self.scaledDimensions(width: baseCGImage.width, height: baseCGImage.height, maxDimension: maxOverride)
            width = scaled.width
            height = scaled.height
            targetCGImage = baseCGImage
        } else {
            width = baseCGImage.width
            height = baseCGImage.height
            targetCGImage = baseCGImage
        }
        let jpegData = try Self.encodeWithCursor(
            image: targetCGImage,
            targetWidth: width,
            targetHeight: height,
            cursorNormalized: cursorNorm,
            quality: qualityOverride ?? jpegQuality
        )

        let elapsed = encodeStart.duration(to: .now)
        let encodeMs = Double(elapsed.components.seconds) * 1000.0
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0

        return CapturedFrame(
            jpegData: jpegData,
            displayID: displayID,
            imageWidth: width,
            imageHeight: height,
            mapper: mapper,
            cursorNormalized: cursorNorm,
            captureTimestampMs: finalTimestampMs,
            encodeDurationMs: encodeMs
        )
    }

    /// Strict, display-specific snapshots. A missing selected display must never fall back to another one.
    static func workspaceFrames(_ workspace: DisplayWorkspace, active: Int, pointer: CGPoint) async throws -> (CapturedFrame, CapturedFrame) {
        let trace = ActivityTimeline.shared.begin(.screenshot)
        defer { ActivityTimeline.shared.end(trace) }
        try workspace.validate()
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let excluded = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        func capture(_ index: Int, dimension: Int) async throws -> CapturedFrame {
            let target = workspace.displays[index]
            guard let display = content.displays.first(where: { $0.displayID == target.id }) else { throw WorkspaceError.layout }
            let filter = SCContentFilter(display: display, excludingApplications: excluded, exceptingWindows: [])
            let config = SCStreamConfiguration()
            let size = scaledDimensions(width: Int(target.bounds.width), height: Int(target.bounds.height), maxDimension: dimension)
            config.width = size.width
            config.height = size.height
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let mapper = CoordinateMapper(cgDisplayBounds: target.bounds)
            let cursor = mapper.toNormalized(screenPoint: pointer)
            let start = ContinuousClock.now
            let jpeg = try encodeWithCursor(image: image, cursorNormalized: cursor, quality: 0.62, showPointer: index == active)
            return CapturedFrame(jpegData: jpeg, displayID: target.id, imageWidth: image.width, imageHeight: image.height,
                                 mapper: mapper, cursorNormalized: cursor, captureTimestampMs: nowMs(),
                                 encodeDurationMs: AgentSession.ms(from: start, to: .now))
        }
        let detail = try await capture(active, dimension: 1280)
        let overview = try await capture(1 - active, dimension: 640)
        try workspace.validate()
        return (detail, overview)
    }

    // MARK: - Helpers

    private static func nowMs() -> UInt64 {
        UInt64(Date().timeIntervalSince1970 * 1000.0)
    }

    private static func scaledDimensions(width: Int, height: Int, maxDimension: Int) -> (width: Int, height: Int) {
        let longest = max(width, height)
        guard longest > maxDimension else {
            return (width & ~1, height & ~1)
        }
        let ratio = Double(maxDimension) / Double(longest)
        let w = max(64, Int((Double(width) * ratio).rounded()) & ~1)
        let h = max(64, Int((Double(height) * ratio).rounded()) & ~1)
        return (w, h)
    }

    /// Composites a clear high-contrast pointer arrow at `cursorNormalized` (matching Skydive's `compositeVideoCursor`)
    /// and encodes directly to in-memory JPEG.
    static func encodeWithCursor(
        image: CGImage,
        targetWidth: Int? = nil,
        targetHeight: Int? = nil,
        cursorNormalized: (x: Int, y: Int),
        quality: Double,
        showPointer: Bool = true
    ) throws -> Data {
        let w = targetWidth ?? image.width
        let h = targetHeight ?? image.height
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else {
            throw ScreenStreamError.jpegEncodingFailed
        }

        ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))

        // Overlay a subtle 0..1000 coordinate reference grid & axis ticks ONLY on the model's JPEG
        // (invisible on the user's actual screen!) so VLMs never confuse window-relative vs monitor-relative coordinates.
        drawCoordinateReferenceGrid(in: ctx, width: w, height: h)

        // CoreGraphics bitmap context has Y=0 at bottom, whereas normalized Y=0 is top
        let cx = (CGFloat(cursorNormalized.x) / 1000.0) * CGFloat(w)
        let cy = CGFloat(h) - (CGFloat(cursorNormalized.y) / 1000.0) * CGFloat(h)

        if showPointer { drawHighContrastCursor(in: ctx, tipX: cx, tipY: cy) }

        guard let composited = ctx.makeImage() else {
            throw ScreenStreamError.jpegEncodingFailed
        }

        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else {
            throw ScreenStreamError.jpegEncodingFailed
        }
        let options: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality
        ]
        CGImageDestinationAddImage(dest, composited, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw ScreenStreamError.jpegEncodingFailed
        }
        return mutableData as Data
    }

    private static func drawHighContrastCursor(in ctx: CGContext, tipX: CGFloat, tipY: CGFloat) {
        ctx.saveGState()
        let path = CGMutablePath()
        // Classic pointer polygon pointing up-left in screen space (Y-up in CGContext)
        path.move(to: CGPoint(x: tipX, y: tipY))
        path.addLine(to: CGPoint(x: tipX, y: tipY - 18))
        path.addLine(to: CGPoint(x: tipX + 4.5, y: tipY - 14))
        path.addLine(to: CGPoint(x: tipX + 8.0, y: tipY - 21))
        path.addLine(to: CGPoint(x: tipX + 10.8, y: tipY - 19.5))
        path.addLine(to: CGPoint(x: tipX + 7.2, y: tipY - 12.5))
        path.addLine(to: CGPoint(x: tipX + 13.0, y: tipY - 12.5))
        path.closeSubpath()

        ctx.setFillColor(CGColor(red: 1.0, green: 0.95, blue: 0.2, alpha: 0.95))
        ctx.setStrokeColor(CGColor(red: 0.05, green: 0.05, blue: 0.05, alpha: 1.0))
        ctx.setLineWidth(2.0)
        ctx.addPath(path)
        ctx.drawPath(using: .fillStroke)

        // Small red target dot right on the hotspot tip
        ctx.setFillColor(CGColor(red: 1.0, green: 0.18, blue: 0.18, alpha: 1.0))
        ctx.fillEllipse(in: CGRect(x: tipX - 2.2, y: tipY - 2.2, width: 4.4, height: 4.4))
        ctx.restoreGState()
    }

    /// Full-image guides at each normalized hundred; finer ticks stay on the margins.
    private static func drawCoordinateReferenceGrid(in ctx: CGContext, width: Int, height: Int) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        let wf = CGFloat(width)
        let hf = CGFloat(height)
        ctx.setLineWidth(1)
        ctx.setStrokeColor(CGColor(red: 0.02, green: 0.65, blue: 0.85, alpha: 0.65))
        for index in 1...9 {
            let x = wf * CGFloat(index) / 10
            let y = hf - hf * CGFloat(index) / 10
            ctx.move(to: CGPoint(x: x, y: 0))
            ctx.addLine(to: CGPoint(x: x, y: hf))
            ctx.move(to: CGPoint(x: 0, y: y))
            ctx.addLine(to: CGPoint(x: wf, y: y))
        }
        ctx.strokePath()

        guard width >= 240, height >= 240 else { return }
        ctx.setLineWidth(1.5)
        ctx.setStrokeColor(CGColor(red: 0.05, green: 0.9, blue: 1.0, alpha: 0.85))
        for tick in stride(from: 50, through: 950, by: 50) {
            let x = (CGFloat(tick) / 1000.0) * wf
            let yFromBottom = hf - (CGFloat(tick) / 1000.0) * hf
            let len: CGFloat = (tick % 100 == 0) ? 7.0 : 4.0
            ctx.move(to: CGPoint(x: x, y: hf))
            ctx.addLine(to: CGPoint(x: x, y: hf - len))
            ctx.move(to: CGPoint(x: x, y: 0))
            ctx.addLine(to: CGPoint(x: x, y: len))
            ctx.move(to: CGPoint(x: 0, y: yFromBottom))
            ctx.addLine(to: CGPoint(x: len, y: yFromBottom))
            ctx.move(to: CGPoint(x: wf, y: yFromBottom))
            ctx.addLine(to: CGPoint(x: wf - len, y: yFromBottom))
        }
        ctx.strokePath()

        let font = CTFontCreateWithName("Menlo-Bold" as CFString, 9.5, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0.15, green: 0.95, blue: 1.0, alpha: 0.95)
        ]

        func drawTag(_ label: String, centerX: CGFloat, centerY: CGFloat) {
            let attrStr = NSAttributedString(string: label, attributes: attrs)
            let line = CTLineCreateWithAttributedString(attrStr)
            let bounds = CTLineGetBoundsWithOptions(line, [])
            let padX: CGFloat = 2.5
            let padY: CGFloat = 1.0
            let pillRect = CGRect(
                x: centerX - bounds.width / 2 - padX,
                y: centerY - bounds.height / 2 - padY,
                width: bounds.width + padX * 2,
                height: bounds.height + padY * 2
            )
            ctx.setFillColor(CGColor(red: 0.04, green: 0.06, blue: 0.10, alpha: 0.68))
            ctx.fill(pillRect)
            ctx.textPosition = CGPoint(
                x: pillRect.minX + padX - bounds.minX,
                y: pillRect.minY + padY - bounds.minY
            )
            CTLineDraw(line, ctx)
        }

        // Place X labels along bottom margin (normY=990, far away from macOS top menu bar & browser tabs!)
        // and Y labels along right margin (normX=984, away from left sidebars!)
        for tick in stride(from: 100, through: 900, by: 100) {
            let x = (CGFloat(tick) / 1000.0) * wf
            let yFromBottom = hf - (CGFloat(tick) / 1000.0) * hf
            drawTag("\(tick)", centerX: x, centerY: 11)
            drawTag("\(tick)", centerX: wf - 15, centerY: yFromBottom)
        }

    }
}

extension ScreenStream: SCStreamOutput, SCStreamDelegate {
    public func stream(
        _ stream: SCStream,
        didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
        of outputType: SCStreamOutputType
    ) {
        guard outputType == .screen,
              CMSampleBufferIsValid(sampleBuffer),
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let statusRaw = attachments.first?[.status] as? Int,
              let status = SCFrameStatus(rawValue: statusRaw),
              status == .complete,
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
            return
        }

        let ts = Self.nowMs()
        lock.withLock {
            // A queued callback from the previous display cannot update the new display's frame.
            guard self.stream === stream else { return }
            slot.pixelBuffer = pixelBuffer
            slot.timestampMs = ts
            ActivityTimeline.shared.mark(.screenPrefetch)
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: any Error) {
        lock.withLock {
            guard self.stream === stream else { return }
            self.stream = nil
            activeFilter = nil
            activeStreamConfig = nil
            slot.pixelBuffer = nil
        }
    }
}

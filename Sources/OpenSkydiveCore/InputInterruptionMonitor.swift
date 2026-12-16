import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation

public enum InterruptionReason: Sendable, CustomStringConvertible {
    case emergencyStopShortcut
    case physicalMouseClick
    case physicalMouseMove
    case physicalKeyboard

    public var description: String {
        switch self {
        case .emergencyStopShortcut: return "用户触发急停快捷键（Esc 或 Cmd+.）"
        case .physicalMouseClick: return "检测到真人鼠标点击/滚轮"
        case .physicalMouseMove: return "检测到真人移动鼠标"
        case .physicalKeyboard: return "检测到真人键盘输入"
        }
    }
}

/// System-wide listen-only CGEventTap that:
/// 1. Tracks the human's authentic physical cursor coordinates (`latestHumanMouseLocation`) and button state
///    (ignoring OpenSkydive's synthetic `0x534B5944` events) so `ActionExecutor` can restore the human cursor in <4ms!
/// 2. In Shared-Control Virtual Cursor mode (`allowConcurrentHumanMouse = true`, default), lets the user move and use
///    their physical mouse freely without interrupting AI, while keeping instant `<1ms` `Esc` / `Cmd+.` emergency stop!
public final class InputInterruptionMonitor: @unchecked Sendable {
    private let lock = NSLock()
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var tapThread: Thread?
    private var tapRunLoop: CFRunLoop?

    private var isArmed: Bool = false
    private var anchorMouseLocation: CGPoint?
    private var _latestHumanMouseLocation: CGPoint? = CGEvent(source: nil)?.location
    private var _humanMouseButtonsMask: Int = 0
    private var lastEscapeTime: TimeInterval = 0

    /// When `true` (default), moving/clicking the physical mouse coexists peacefully with OpenSkydive's Virtual Cursor!
    public var allowConcurrentHumanMouse: Bool = true
    public var pointerMoveThreshold: CGFloat = 24.0

    public var onInterrupt: (@Sendable (InterruptionReason) -> Void)?

    public init() {}

    /// Latest authentic physical mouse position from real human hardware events (unaffected by synthetic warps).
    public var latestHumanMouseLocation: CGPoint? {
        lock.withLock { _latestHumanMouseLocation }
    }

    /// True while the user is physically holding down left or right mouse button (e.g. dragging a window or selecting text).
    public var isHumanMouseButtonDown: Bool {
        let maskDown = lock.withLock { _humanMouseButtonsMask != 0 }
        if !maskDown { return false }
        // Cross-check hardware HID button state so a missed mouseUp can never leave it stuck true
        let leftPressed = CGEventSource.buttonState(.hidSystemState, button: .left)
        let rightPressed = CGEventSource.buttonState(.hidSystemState, button: .right)
        if !leftPressed && !rightPressed {
            lock.withLock { _humanMouseButtonsMask = 0 }
            return false
        }
        return true
    }

    /// Starts the background listen-only event tap thread.
    public func start() {
        if lock.withLock({ eventTap != nil }) {
            return
        }
        if let initial = CGEvent(source: nil)?.location {
            lock.withLock { _latestHumanMouseLocation = initial }
        }

        let thread = Thread { [weak self] in
            self?.runEventTapLoop()
        }
        thread.name = "dev.openskydive.input-monitor"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    public func stop() {
        let rl: CFRunLoop? = lock.withLock {
            isArmed = false
            if let tap = eventTap {
                CGEvent.tapEnable(tap: tap, enable: false)
            }
            let r = tapRunLoop
            eventTap = nil
            runLoopSource = nil
            tapRunLoop = nil
            tapThread = nil
            return r
        }
        if let rl {
            CFRunLoopStop(rl)
        }
    }

    /// Arms emergency-stop monitoring while an agent turn is actively executing.
    public func arm() {
        let currentPos = CGEvent(source: nil)?.location
        lock.withLock {
            isArmed = true
            anchorMouseLocation = currentPos
            if _latestHumanMouseLocation == nil {
                _latestHumanMouseLocation = currentPos
            }
        }
    }

    /// Disarms monitoring when the agent is idle.
    public func disarm() {
        lock.withLock {
            isArmed = false
            anchorMouseLocation = nil
        }
    }

    private func runEventTapLoop() {
        var mask: CGEventMask = 0
        let watched: [CGEventType] = [
            .mouseMoved,
            .leftMouseDown,
            .leftMouseUp,
            .rightMouseDown,
            .rightMouseUp,
            .otherMouseDown,
            .otherMouseUp,
            .leftMouseDragged,
            .rightMouseDragged,
            .scrollWheel,
            .keyDown
        ]
        for t in watched {
            mask |= (1 << t.rawValue)
        }

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<InputInterruptionMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            monitor.handleTapEvent(type: type, event: event)
            return Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: selfPtr
        ) else {
            return
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        let currentRL = CFRunLoopGetCurrent()

        lock.withLock {
            self.eventTap = tap
            self.runLoopSource = source
            self.tapRunLoop = currentRL
        }

        if let source {
            CFRunLoopAddSource(currentRL, source, .commonModes)
        }
        CGEvent.tapEnable(tap: tap, enable: true)
        CFRunLoopRun()
    }

    private func handleTapEvent(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = lock.withLock({ eventTap }) {
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            return
        }

        // Ignore synthetic events injected by OpenSkydive itself!
        if event.getIntegerValueField(.eventSourceUserData) == kOpenSkydiveSyntheticMagic {
            return
        }

        // Record authentic human physical mouse position & button press state
        switch type {
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged:
            let pt = event.location
            lock.withLock { _latestHumanMouseLocation = pt }
        case .leftMouseDown:
            let pt = event.location
            lock.withLock {
                _latestHumanMouseLocation = pt
                _humanMouseButtonsMask |= 1
            }
        case .leftMouseUp:
            let pt = event.location
            lock.withLock {
                _latestHumanMouseLocation = pt
                _humanMouseButtonsMask &= ~1
            }
        case .rightMouseDown, .otherMouseDown:
            let pt = event.location
            lock.withLock {
                _latestHumanMouseLocation = pt
                _humanMouseButtonsMask |= 2
            }
        case .rightMouseUp, .otherMouseUp:
            let pt = event.location
            lock.withLock {
                _latestHumanMouseLocation = pt
                _humanMouseButtonsMask &= ~2
            }
        default:
            break
        }

        // Global emergency stop shortcuts: Cmd+. or Esc (single Esc while armed, double-Esc anytime)
        if type == .keyDown {
            let keyCode = Int(event.getIntegerValueField(.keyboardEventKeycode))
            let flags = event.flags
            if flags.contains(.maskCommand) && keyCode == kVK_ANSI_Period {
                fireInterrupt(.emergencyStopShortcut)
                return
            }
            if keyCode == kVK_Escape {
                let now = ProcessInfo.processInfo.systemUptime
                let shouldStop: Bool = lock.withLock {
                    let isDouble = (now - lastEscapeTime < 0.45)
                    lastEscapeTime = isDouble ? 0 : now
                    return isDouble || isArmed
                }
                if shouldStop {
                    fireInterrupt(.emergencyStopShortcut)
                    return
                }
            }
        }

        // In Shared-Control Virtual Cursor mode, physical mouse usage coexists freely without killing AI tasks!
        if allowConcurrentHumanMouse {
            return
        }

        let (armed, anchor): (Bool, CGPoint?) = lock.withLock {
            (isArmed, anchorMouseLocation)
        }
        guard armed else { return }

        switch type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel:
            fireInterrupt(.physicalMouseClick)
        case .keyDown:
            fireInterrupt(.physicalKeyboard)
        case .mouseMoved, .leftMouseDragged:
            let loc = event.location
            if let anchor {
                if hypot(loc.x - anchor.x, loc.y - anchor.y) >= pointerMoveThreshold {
                    fireInterrupt(.physicalMouseMove)
                }
            } else {
                lock.withLock { anchorMouseLocation = loc }
            }
        default:
            break
        }
    }

    private func fireInterrupt(_ reason: InterruptionReason) {
        let handler: (@Sendable (InterruptionReason) -> Void)? = lock.withLock {
            guard isArmed || reason == .emergencyStopShortcut else { return nil }
            isArmed = false
            anchorMouseLocation = nil
            return onInterrupt
        }
        handler?(reason)
    }
}

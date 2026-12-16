import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public struct PermissionStatus: Sendable, Equatable {
    public let accessibilityGranted: Bool
    public let screenRecordingGranted: Bool

    public var allGranted: Bool {
        accessibilityGranted && screenRecordingGranted
    }
}

/// Manages macOS TCC permission detection, automatic system prompts, System Settings deep-links,
/// Finder reveal, and stale ad-hoc signature TCC reset.
public enum PermissionHelper {
    public static func currentStatus() -> PermissionStatus {
        PermissionStatus(
            accessibilityGranted: AXIsProcessTrusted(),
            screenRecordingGranted: CGPreflightScreenCaptureAccess()
        )
    }

    /// Automatically triggers native macOS permission prompts and opens the corresponding System Settings pane
    /// for whichever permission is currently missing.
    @MainActor
    public static func promptAndOpenSettingsForMissingPermissions() {
        let status = currentStatus()
        guard !status.allGranted else { return }

        if !status.accessibilityGranted {
            DiagnosticLog.info("Missing Accessibility permission -> prompting & opening Privacy_Accessibility")
            requestAccessibilityPromptAndSettings()
        }

        if !status.screenRecordingGranted {
            DiagnosticLog.info("Missing Screen Recording permission -> prompting & opening Privacy_ScreenCapture")
            requestScreenRecordingPromptAndSettings(openSettingsPane: status.accessibilityGranted)
        }
    }

    @MainActor
    public static func requestAccessibilityPromptAndSettings() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let opts = [key: kCFBooleanTrue!] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    @MainActor
    public static func requestScreenRecordingPromptAndSettings(openSettingsPane: Bool = true) {
        _ = CGRequestScreenCaptureAccess()
        if openSettingsPane,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    /// Highlights `OpenSkydive.app` directly in Finder so the user can drag-and-drop it into System Settings in 1 second.
    @MainActor
    public static func revealCurrentAppInFinder() {
        let bundleURL = Bundle.main.bundleURL
        NSWorkspace.shared.activateFileViewerSelecting([bundleURL])
    }

    /// Clears stale ad-hoc CDHash TCC entries for this bundle ID and relaunches the app so macOS pops fresh native dialogs.
    @MainActor
    public static func resetTCCAndRelaunch() {
        let bundleID = Bundle.main.bundleIdentifier ?? "dev.openskydive.gemini-mvp"
        DiagnosticLog.info("Resetting TCC entries via tccutil for \(bundleID) and relaunching...")

        let resetProc = Process()
        resetProc.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        resetProc.arguments = ["reset", "All", bundleID]
        try? resetProc.run()
        resetProc.waitUntilExit()

        let appPath = Bundle.main.bundleURL.path
        if appPath.hasSuffix(".app") {
            let openProc = Process()
            openProc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            openProc.arguments = ["-n", appPath]
            try? openProc.run()
            NSApp.terminate(nil)
        } else {
            promptAndOpenSettingsForMissingPermissions()
        }
    }
}

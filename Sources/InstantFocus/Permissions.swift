import AppKit

enum Permissions {
    /// Ask for Accessibility, which both event taps need. An ad-hoc–signed rebuild no longer
    /// matches its old entry (it still looks enabled but isn't), so clear that first, as ISS does.
    static func promptIfNeeded() {
        guard !isTrusted else { return }
        if let id = Bundle.main.bundleIdentifier {
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", "Accessibility", id]
            if (try? reset.run()) != nil { reset.waitUntilExit() }
        }
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)
        // From macOS 27.3 that call shows no prompt for this ad-hoc–signed app and doesn't add it
        // to the Accessibility list (the system logs the request as noShow / notEntitled), so on a
        // new Mac nothing would happen. Open the list instead, where it can be added with +.
        if #available(macOS 27.3, *) { openSettings() }
    }

    /// Allowed to control every app. From macOS 27.3, Accessibility can be allowed per app, and
    /// AXIsProcessTrusted is already true when just one is allowed; the event taps need them all.
    private static var isTrusted: Bool {
        if #available(macOS 27.3, *) {
            return AXIsProcessTrustedWithOptions(
                [kAXTrustedCheckOptionTargetBundleIdentifier: kAXTrustedCheckTargetAllApplications] as CFDictionary)
        }
        return AXIsProcessTrusted()
    }

    static func openSettings() {
        NSWorkspace.shared.open(
            URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}

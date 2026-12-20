import AppKit
import ISS

enum Focuser {
    /// A jump is under way: its swipes are posted and its Space isn't showing yet. Jumps never
    /// overlap. One started mid-switch is worked out from a Space the Dock hasn't reached, and on
    /// macOS 27 a swipe past the last Space leaves the Dock stuck on a black screen. Between
    /// full-screen apps that happened easily: every full-screen Space a switch passes or lands on
    /// brings its app forward, and with "all app switching instant" each of those asked for a jump.
    private static var inFlight = false
    /// The latest shortcut pressed during a jump; it runs once the jump is over.
    private static var queued: AppShortcut?
    /// The last jump. Until a second after its swipes (`settle`), ISS counts from that index
    /// instead of reading the current Space.
    private static var last: (space: UInt64, index: Int, at: Date)?
    private static let settle: TimeInterval = 1.05  // ISS's kPredictionTTL, plus a margin

    /// Bring `item`'s app forward. First jump to the Space holding its window via ISS,
    /// so by the time macOS activates the app there's nothing to animate.
    static func focus(_ item: AppShortcut) {
        if inFlight { queued = item; return }
        let app = item.bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        if !jump(to: app, then: { activate(item.url) }) { activate(item.url) }
    }

    /// An app came forward some other way (⌘Tab, Dock, …) and macOS didn't switch Spaces
    /// (that's turned off): switch to its window's Space instantly and keep it in front.
    /// Not during a jump, nor for an app that's no longer in front: those are the apps of the
    /// Spaces a jump went through.
    static func reveal(_ app: NSRunningApplication) {
        guard !inFlight, app.processIdentifier == NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let url = app.bundleURL else { return }
        jump(to: app) { activate(url) }
    }

    /// Instantly switch to the Space holding `app`'s frontmost window, then run `done` once it shows.
    /// False when no switch is needed (a window is already on screen) or possible.
    @discardableResult
    private static func jump(to app: NSRunningApplication?, then done: @escaping () -> Void) -> Bool {
        guard let app, let target = Spaces.target(for: app.processIdentifier) else { return false }

        // ISS would count from the last jump's index, but that Space isn't showing there now:
        // the switch didn't land, or macOS moved the Space ("Automatically rearrange Spaces based
        // on most recent use" moves full-screen apps). The swipes would overshoot, so wait until
        // ISS reads the current Space again, then look afresh.
        if let last, case let wait = settle - Date().timeIntervalSince(last.at), wait > 0,
           !(Spaces.isVisible(last.space) && Spaces.index(of: last.space) == last.index) {
            inFlight = true
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                inFlight = false
                if !jump(to: app, then: done) { finish(done) }
            }
            return true
        }

        // ISS switches the Space on the display under the cursor, so put the cursor
        // on the target window's display first (mouse follows focus).
        if Spaces.display(at: Spaces.cursor) != Spaces.display(at: target.center) {
            CGWarpMouseCursorPosition(target.center)
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        guard iss_switch_to_index(UInt32(target.index)) else { return false }
        last = (target.space, target.index, Date())
        inFlight = true

        // Continue as soon as the Space is showing. Poll off the main thread: ISS's event tap
        // runs on the main run loop and must keep processing during the switch.
        DispatchQueue.global(qos: .userInteractive).async {
            let start = Date()
            while !Spaces.isVisible(target.space), Date().timeIntervalSince(start) < 0.5 {
                usleep(2_000)
            }
            DispatchQueue.main.async {
                inFlight = false
                finish(done)
            }
        }
        return true
    }

    /// End a jump: bring its app forward, then take the shortcut pressed meanwhile, if any.
    private static func finish(_ done: () -> Void) {
        done()
        if let item = queued {
            queued = nil
            focus(item)
        }
    }

    /// Same as `open -a`: launches the app if needed, unhides it, brings it forward.
    private static func activate(_ url: URL) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }
}

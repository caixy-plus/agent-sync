import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  private static let showMainWindowNotification = Notification.Name("com.agentsync.desktop.showMainWindow")

  override func applicationDidFinishLaunching(_ notification: Notification) {
    let env = ProcessInfo.processInfo.environment
    let allowMulti = env["AGENT_SYNC_ALLOW_MULTI_INSTANCE"] == "1" ||
      env["AGENT_SYNC_DESKTOP_STATE_DIR"] != nil
    if !allowMulti, let bundleId = Bundle.main.bundleIdentifier {
      let currentPid = ProcessInfo.processInfo.processIdentifier
      let bundleURL = Bundle.main.bundleURL.resolvingSymlinksInPath()
      let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleId)
        .filter {
          $0.processIdentifier != currentPid &&
          $0.bundleURL?.resolvingSymlinksInPath() == bundleURL
        }
      if let existing = others.first {
        if !CommandLine.arguments.contains("--hidden") {
          DistributedNotificationCenter.default().post(
            name: Self.showMainWindowNotification,
            object: bundleId
          )
          existing.activate(options: [.activateAllWindows, .activateIgnoringOtherApps])
        }
        NSApp.terminate(nil)
        return
      }
      DistributedNotificationCenter.default().addObserver(
        self,
        selector: #selector(handleShowMainWindowNotification),
        name: Self.showMainWindowNotification,
        object: bundleId
      )
    }
  }

  @objc private func handleShowMainWindowNotification() {
    DispatchQueue.main.async { [weak self] in
      NSApp.setActivationPolicy(.regular)
      self?.mainFlutterWindow?.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
  }

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return false
  }

  override func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
    if !flag {
      NSApp.setActivationPolicy(.regular)
      mainFlutterWindow?.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}

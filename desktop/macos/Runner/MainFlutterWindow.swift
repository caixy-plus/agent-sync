import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  private static let launchAgentLabel = Bundle.main.bundleIdentifier ?? "com.agentsync.app"

  override func awakeFromNib() {
    styleMask.insert(.fullSizeContentView)
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    let defaultSize = NSSize(width: 980, height: 660)
    self.setContentSize(defaultSize)
    self.minSize = NSSize(width: 840, height: 560)
    self.center()

    let startHidden = CommandLine.arguments.contains("--hidden")
    if startHidden {
      self.setIsVisible(false)
      self.orderOut(nil)
      NSApp.setActivationPolicy(.accessory)
    }

    FlutterMethodChannel(
      name: "agent_sync/window_theme",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { [weak self] call, result in
      guard call.method == "apply" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let window = self, let args = call.arguments as? [String: Any],
            let rgb = args["background"] as? Int, let dark = args["dark"] as? Bool else {
        result(FlutterError(code: "WINDOW_THEME", message: "Invalid window theme", details: nil))
        return
      }
      window.appearance = args["system"] as? Bool == true
        ? nil : NSAppearance(named: dark ? .darkAqua : .aqua)
      if #available(macOS 11.0, *) { window.titlebarSeparatorStyle = .none }
      window.backgroundColor = NSColor(
        srgbRed: CGFloat((rgb >> 16) & 255) / 255,
        green: CGFloat((rgb >> 8) & 255) / 255,
        blue: CGFloat(rgb & 255) / 255, alpha: 1)
      result(nil)
    }

    FlutterMethodChannel(
      name: "launch_at_startup",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    ).setMethodCallHandler { call, result in
      switch call.method {
      case "launchAtStartupIsEnabled":
        result(FileManager.default.fileExists(atPath: Self.launchAgentPlistURL().path))
      case "launchAtStartupSetEnabled":
        let args = call.arguments as? [String: Any]
        let enabled = (args?["setEnabledValue"] as? Bool) ?? false
        let launchHidden = (args?["startHidden"] as? Bool) ?? true
        do {
          try Self.setLaunchAgentEnabled(enabled, launchHidden: launchHidden)
          result(true)
        } catch {
          result(
            FlutterError(
              code: "LAUNCH_AT_STARTUP_ERROR",
              message: error.localizedDescription,
              details: nil
            )
          )
        }
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    RegisterGeneratedPlugins(registry: flutterViewController)
    super.awakeFromNib()
    if startHidden {
      // No window appearance callback is sent for a background launch.
      flutterViewController.engine.run(withEntrypoint: nil)
    }
  }

  private static func launchAgentPlistURL() -> URL {
    let homeURL: URL
    if let envHome = ProcessInfo.processInfo.environment["HOME"], !envHome.isEmpty {
      homeURL = URL(fileURLWithPath: envHome, isDirectory: true)
    } else {
      homeURL = FileManager.default.homeDirectoryForCurrentUser
    }
    return homeURL
      .appendingPathComponent("Library/LaunchAgents", isDirectory: true)
      .appendingPathComponent("\(launchAgentLabel).plist", isDirectory: false)
  }

  private static func setLaunchAgentEnabled(_ enabled: Bool, launchHidden: Bool) throws {
    let plistURL = launchAgentPlistURL()
    if !enabled {
      if FileManager.default.fileExists(atPath: plistURL.path) {
        try FileManager.default.removeItem(atPath: plistURL.path)
      }
      return
    }
    guard let execPath = Bundle.main.executablePath else { return }
    let dirURL = plistURL.deletingLastPathComponent()
    try FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
    var programArgs: [String] = [execPath]
    if launchHidden {
      programArgs.append("--hidden")
    }
    let plist: [String: Any] = [
      "Label": launchAgentLabel,
      "ProgramArguments": programArgs,
      "RunAtLoad": true,
    ]
    let data = try PropertyListSerialization.data(
      fromPropertyList: plist,
      format: .xml,
      options: 0
    )
    try data.write(to: plistURL, options: .atomic)
  }
}

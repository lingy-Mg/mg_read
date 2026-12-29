// Owns the Flutter window and forwards registered file drops to LocalImportBridge.
// NSWindow does not implement the Swift NSDraggingDestination methods; declare
// protocol conformance so AppKit can dispatch them without an invalid override.
import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow, NSDraggingDestination {
  private let sizeKey = "MainWindowSize"

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    LocalImportBridge.install(messenger: flutterViewController.engine.binaryMessenger)
    registerForDraggedTypes([.fileURL])

    super.awakeFromNib()
    guard !CommandLine.arguments.contains(where: {
      $0 == "--source-check-all" || $0 == "--source-check" || $0.hasPrefix("--source-check=")
    }) else { return }

    // Own the size only. AppKit frame restoration would also restore position.
    isRestorable = false
    if let work = NSScreen.screens.first?.visibleFrame {
      var size = frame.size
      if let saved = UserDefaults.standard.array(forKey: sizeKey) as? [Double],
         saved.count == 2, saved.allSatisfy({ $0.isFinite && $0 > 0 }) {
        size = NSSize(width: saved[0], height: saved[1])
      }
      size.width = min(size.width, work.width)
      size.height = min(size.height, work.height)
      setFrame(NSRect(x: work.midX - size.width / 2, y: work.midY - size.height / 2,
                      width: size.width, height: size.height), display: false)
    }
    for name in [NSWindow.didEndLiveResizeNotification, NSWindow.willCloseNotification] {
      NotificationCenter.default.addObserver(
        self, selector: #selector(saveNormalSize(_:)), name: name, object: self)
    }
    NotificationCenter.default.addObserver(
      self, selector: #selector(saveNormalSize(_:)),
      name: NSApplication.willTerminateNotification, object: nil)
  }

  @objc private func saveNormalSize(_ notification: Notification) {
    guard !isMiniaturized, !isZoomed, !styleMask.contains(.fullScreen) else { return }
    UserDefaults.standard.set([Double(frame.width), Double(frame.height)], forKey: sizeKey)
  }

  func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    LocalImportBridge.acceptsDrop(sender) ? .copy : []
  }

  func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    LocalImportBridge.handleDrop(sender)
  }
}

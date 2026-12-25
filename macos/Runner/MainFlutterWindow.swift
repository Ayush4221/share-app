import Cocoa
import FlutterMacOS
import QuickLookThumbnailing

class MainFlutterWindow: NSWindow {
  private var bridge: Bridge?

  override func awakeFromNib() {
    let controller = FlutterViewController()
    contentViewController = controller
    title = "Hotspot Drop"
    contentMinSize = NSSize(width: 400, height: 620)
    setContentSize(NSSize(width: 460, height: 800))
    center()
    setFrameAutosaveName("main")

    RegisterGeneratedPlugins(registry: controller)
    bridge = Bridge(controller: controller, window: self)
    super.awakeFromNib()
  }
}

/// What only the Mac can do for the Flutter side: choosing, dropping, opening and picturing files.
final class Bridge {
  private let channel: FlutterMethodChannel
  private weak var window: NSWindow?
  private var activity: NSObjectProtocol?

  init(controller: FlutterViewController, window: NSWindow) {
    self.window = window
    channel = FlutterMethodChannel(name: "hotspot_drop", binaryMessenger: controller.engine.binaryMessenger)

    let drop = DropView(frame: controller.view.bounds)
    drop.autoresizingMask = [.width, .height]
    drop.onHover = { [channel] over in channel.invokeMethod("hover", arguments: over) }
    drop.onDrop = { [channel] paths in channel.invokeMethod("dropped", arguments: paths) }
    controller.view.addSubview(drop)

    channel.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    switch call.method {
    case "folder":
      let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
      result(downloads?.appendingPathComponent("Hotspot Drop").path)
    case "pick":
      pick(result)
    case "open":
      if let path = call.arguments as? String { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
      result(nil)
    case "openFolder":
      if let path = call.arguments as? String {
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
      }
      result(nil)
    case "awake":
      // Keeps the Mac from sleeping, and from slowing this app down, while files move.
      if let activity { ProcessInfo.processInfo.endActivity(activity) }
      activity = nil
      if call.arguments as? Bool == true {
        activity = ProcessInfo.processInfo.beginActivity(
          options: [.userInitiated, .idleSystemSleepDisabled], reason: "Files are moving")
      }
      result(nil)
    case "thumbnail":
      thumbnail(call.arguments as? String, result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func pick(_ result: @escaping FlutterResult) {
    guard let window else { return result(nil) }
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = true
    panel.canChooseDirectories = false
    panel.prompt = "Send"
    panel.beginSheetModal(for: window) { answer in
      result(answer == .OK ? panel.urls.map(\.path) : nil)
    }
  }

  private func thumbnail(_ path: String?, _ result: @escaping FlutterResult) {
    guard let path else { return result(nil) }
    let request = QLThumbnailGenerator.Request(
      fileAt: URL(fileURLWithPath: path), size: CGSize(width: 192, height: 192), scale: 1, representationTypes: .thumbnail)
    QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { picture, _ in
      let png = picture.flatMap { NSBitmapImageRep(cgImage: $0.cgImage).representation(using: .png, properties: [:]) }
      DispatchQueue.main.async { result(png.map { FlutterStandardTypedData(bytes: $0) }) }
    }
  }
}

/// Lies over the window to catch files. Clicks pass on to the view below it.
final class DropView: NSView {
  var onHover: ((Bool) -> Void)?
  var onDrop: (([String]) -> Void)?

  override init(frame: NSRect) {
    super.init(frame: frame)
    registerForDraggedTypes([.fileURL])
  }

  required init?(coder: NSCoder) { fatalError("Not made from a nib") }

  /// The click that brings the window to the front counts too.
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    onHover?(true)
    return .copy
  }

  override func draggingExited(_ sender: NSDraggingInfo?) { onHover?(false) }

  override func draggingEnded(_ sender: NSDraggingInfo) { onHover?(false) }

  override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    let urls = sender.draggingPasteboard.readObjects(
      forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    onDrop?(urls.map(\.path))
    return !urls.isEmpty
  }
}

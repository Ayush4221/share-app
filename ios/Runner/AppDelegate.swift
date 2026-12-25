import AVFoundation
import Flutter
import PhotosUI
import QuickLook
import QuickLookThumbnailing
import UIKit
import UniformTypeIdentifiers

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var bridge: Bridge?

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    bridge = Bridge(messenger: engineBridge.applicationRegistrar.messenger())
  }
}

/// What only the iPhone can do for the Flutter side: scanning, choosing, opening and picturing files.
final class Bridge: NSObject {
  private let channel: FlutterMethodChannel
  private var picking: FlutterResult?
  private var shown: URL?
  private var moving = false
  private var background = UIBackgroundTaskIdentifier.invalid

  /// Copies of chosen files, until they have been sent.
  private let outbox = FileManager.default.temporaryDirectory.appendingPathComponent("outbox", isDirectory: true)

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "hotspot_drop", binaryMessenger: messenger)
    super.init()
    try? FileManager.default.removeItem(at: outbox)
    channel.setMethodCallHandler { [weak self] call, result in self?.handle(call, result) }
    let center = NotificationCenter.default
    center.addObserver(self, selector: #selector(left), name: UIApplication.didEnterBackgroundNotification, object: nil)
    center.addObserver(self, selector: #selector(returned), name: UIApplication.willEnterForegroundNotification, object: nil)
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let path = call.arguments as? String
    switch call.method {
    case "folder":
      // The Files app shows this folder as On My iPhone, Hotspot Drop.
      result(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path)
    case "scan":
      scan(result)
    case "pick":
      pick(photos: path == "photos", result)
    case "discard":
      if let path { discard(URL(fileURLWithPath: path)) }
      result(nil)
    case "open":
      if let path { open(URL(fileURLWithPath: path)) }
      result(nil)
    case "openFolder":
      if let path {
        var files = URLComponents()
        files.scheme = "shareddocuments"
        files.host = ""
        files.path = path
        if let url = files.url { UIApplication.shared.open(url) }
      }
      result(nil)
    case "awake":
      moving = call.arguments as? Bool == true
      UIApplication.shared.isIdleTimerDisabled = moving
      if !moving { endBackground() }
      result(nil)
    case "thumbnail":
      thumbnail(path, result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private var top: UIViewController? {
    let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
    var top = (windows.first(where: \.isKeyWindow) ?? windows.first)?.rootViewController
    while let next = top?.presentedViewController { top = next }
    return top
  }

  // MARK: Background

  /// iOS gives an app that was left about half a minute to finish. After that, files wait until it is open again.
  @objc private func left() {
    guard moving, background == .invalid else { return }
    background = UIApplication.shared.beginBackgroundTask { [weak self] in self?.endBackground() }
  }

  @objc private func returned() { endBackground() }

  private func endBackground() {
    guard background != .invalid else { return }
    UIApplication.shared.endBackgroundTask(background)
    background = .invalid
  }

  // MARK: Scanning

  private func scan(_ result: @escaping FlutterResult) {
    guard AVCaptureDevice.default(for: .video) != nil else {
      return result(FlutterError(code: "camera", message: "There is no camera here. Type the address instead.", details: nil))
    }
    AVCaptureDevice.requestAccess(for: .video) { allowed in
      DispatchQueue.main.async { [weak self] in
        guard allowed, let top = self?.top else {
          return result(FlutterError(
            code: "camera", message: "Allow the camera for Hotspot Drop in Settings, or type the address.", details: nil))
        }
        let scanner = Scanner()
        scanner.modalPresentationStyle = .fullScreen
        scanner.onEnd = { code in top.dismiss(animated: true) { result(code) } }
        top.present(scanner, animated: true)
      }
    }
  }

  // MARK: Choosing

  private func pick(photos: Bool, _ result: @escaping FlutterResult) {
    guard picking == nil, let top else { return result(nil) }
    picking = result
    if photos {
      var configuration = PHPickerConfiguration()
      configuration.selectionLimit = 0
      // The original, without converting it first.
      configuration.preferredAssetRepresentationMode = .current
      let picker = PHPickerViewController(configuration: configuration)
      picker.delegate = self
      picker.presentationController?.delegate = self
      top.present(picker, animated: true)
    } else {
      let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
      picker.allowsMultipleSelection = true
      picker.delegate = self
      top.present(picker, animated: true)
    }
  }

  private func picked(_ files: [URL]) {
    picking?(files.map(\.path))
    picking = nil
  }

  /// Moves a file that iOS lends to us into a folder of its own, so that equal names don't clash.
  private func keep(_ file: URL) -> URL? {
    let folder = outbox.appendingPathComponent(UUID().uuidString, isDirectory: true)
    let kept = folder.appendingPathComponent(file.lastPathComponent)
    do {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
      do {
        try FileManager.default.moveItem(at: file, to: kept)
      } catch {
        try FileManager.default.copyItem(at: file, to: kept)
      }
      return kept
    } catch {
      return nil
    }
  }

  private func discard(_ file: URL) {
    let folder = file.standardizedFileURL.deletingLastPathComponent()
    guard folder.deletingLastPathComponent().path == outbox.standardizedFileURL.path else { return }
    try? FileManager.default.removeItem(at: folder)
  }

  // MARK: Showing

  private func open(_ file: URL) {
    shown = file
    let preview = QLPreviewController()
    preview.dataSource = self
    top?.present(preview, animated: true)
  }

  private func thumbnail(_ path: String?, _ result: @escaping FlutterResult) {
    guard let path else { return result(nil) }
    let request = QLThumbnailGenerator.Request(
      fileAt: URL(fileURLWithPath: path), size: CGSize(width: 192, height: 192), scale: 1, representationTypes: .thumbnail)
    QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { picture, _ in
      let png = picture?.uiImage.pngData()
      DispatchQueue.main.async { result(png.map { FlutterStandardTypedData(bytes: $0) }) }
    }
  }
}

extension Bridge: PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate {
  func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
    picker.dismiss(animated: true)
    var files = [URL?](repeating: nil, count: results.count)
    let group = DispatchGroup()
    for (index, result) in results.enumerated() {
      let types = result.itemProvider.registeredTypeIdentifiers
      // A Live Photo also offers a folder, which can't be sent.
      let wanted = types.first { id in
        guard let type = UTType(id) else { return false }
        return type.conforms(to: .movie) || type.conforms(to: .image)
      }
      guard let type = wanted ?? types.first else { continue }
      group.enter()
      result.itemProvider.loadFileRepresentation(forTypeIdentifier: type) { [weak self] file, _ in
        // The file is gone when this block ends.
        let kept = file.flatMap { self?.keep($0) }
        DispatchQueue.main.async {
          files[index] = kept
          group.leave()
        }
      }
    }
    group.notify(queue: .main) { [weak self] in
      let ready = files.compactMap { $0 }
      if ready.isEmpty && !results.isEmpty {
        self?.picking?(FlutterError(code: "photos", message: "These photos could not be read. Try again.", details: nil))
        self?.picking = nil
      } else {
        self?.picked(ready)
      }
    }
  }

  /// Swiped away. The picker itself says nothing then.
  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) { picked([]) }
}

extension Bridge: UIDocumentPickerDelegate {
  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    picked(urls.compactMap(keep))
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { picked([]) }
}

extension Bridge: QLPreviewControllerDataSource {
  func numberOfPreviewItems(in controller: QLPreviewController) -> Int { shown == nil ? 0 : 1 }

  func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
    (shown ?? outbox) as NSURL
  }
}

/// The camera over the whole screen, until it sees a QR code.
final class Scanner: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
  var onEnd: ((String?) -> Void)?
  private let session = AVCaptureSession()
  private let queue = DispatchQueue(label: "scanner")
  private var picture: AVCaptureVideoPreviewLayer?

  override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = .black

    let output = AVCaptureMetadataOutput()
    if let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
      session.canAddInput(input), session.canAddOutput(output)
    {
      session.addInput(input)
      session.addOutput(output)
      output.setMetadataObjectsDelegate(self, queue: .main)
      output.metadataObjectTypes = output.availableMetadataObjectTypes.filter { $0 == .qr }
    }
    let layer = AVCaptureVideoPreviewLayer(session: session)
    layer.videoGravity = .resizeAspectFill
    view.layer.addSublayer(layer)
    picture = layer

    let words = UILabel()
    words.text = "Point at the code on the Android phone"
    words.textColor = .white
    words.font = .preferredFont(forTextStyle: .headline)
    words.adjustsFontForContentSizeCategory = true
    words.textAlignment = .center
    words.numberOfLines = 0
    words.layer.shadowOpacity = 0.7
    words.layer.shadowOffset = .zero

    var look = UIButton.Configuration.filled()
    look.title = "Cancel"
    look.baseBackgroundColor = .white
    look.baseForegroundColor = .black
    look.cornerStyle = .capsule
    look.contentInsets = NSDirectionalEdgeInsets(top: 16, leading: 36, bottom: 16, trailing: 36)
    let cancel = UIButton(configuration: look, primaryAction: UIAction { [weak self] _ in self?.end(nil) })

    for item in [words, cancel] {
      item.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(item)
    }
    let safe = view.safeAreaLayoutGuide
    NSLayoutConstraint.activate([
      words.topAnchor.constraint(equalTo: safe.topAnchor, constant: 28),
      words.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 24),
      words.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -24),
      cancel.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
      cancel.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -20),
    ])
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    picture?.frame = view.bounds
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    queue.async { [session] in session.startRunning() }
  }

  func metadataOutput(
    _ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection
  ) {
    guard let code = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
    end(code)
  }

  private func end(_ code: String?) {
    guard let onEnd else { return }
    self.onEnd = nil
    queue.async { [session] in session.stopRunning() }
    if code != nil { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    onEnd(code)
  }
}

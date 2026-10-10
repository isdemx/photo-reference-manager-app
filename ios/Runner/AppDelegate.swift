
import UIKit
import Flutter
import AVFoundation
import Photos

@main
@objc class AppDelegate: FlutterAppDelegate {
  
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {

    let controller : FlutterViewController = window?.rootViewController as! FlutterViewController
    let cameraCapabilitiesChannel = FlutterMethodChannel(
      name: "refma/camera_capabilities",
      binaryMessenger: controller.binaryMessenger
    )
    cameraCapabilitiesChannel.setMethodCallHandler { (call, result) in
      guard call.method == "getModuleCalibrations" else {
        result(FlutterMethodNotImplemented)
        return
      }
      result(self.readCameraCalibrations())
    }
    let cameraExportChannel = FlutterMethodChannel(
      name: "refma/camera_export",
      binaryMessenger: controller.binaryMessenger
    )
    cameraExportChannel.setMethodCallHandler { (call, result) in
      guard call.method == "saveImageToPhoneGallery" else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
            let path = args["path"] as? String,
            FileManager.default.fileExists(atPath: path) else {
        result(FlutterError(code: "source_unavailable", message: "The temporary camera frame is unavailable.", details: nil))
        return
      }
      self.saveImageToPhotoLibrary(URL(fileURLWithPath: path), result: result)
    }
    let tempDirChannel = FlutterMethodChannel(name: "my_app/temp_dir",
                                              binaryMessenger: controller.binaryMessenger)
    tempDirChannel.setMethodCallHandler({
      (call: FlutterMethodCall, result: @escaping FlutterResult) -> Void in
      if call.method == "getNSTemporaryDirectory" {
        let tmpDir = NSTemporaryDirectory()
        result(tmpDir)
      } else {
        result(FlutterMethodNotImplemented)
      }
    })

    let sharedImportChannel = FlutterMethodChannel(
      name: "refma/shared_import",
      binaryMessenger: controller.binaryMessenger
    )
    sharedImportChannel.setMethodCallHandler { (call, result) in
      let appGroupId = "group.app.greenmonster.photoreferencemanager"
      let inboxFolder = "SharedInbox"
      let manifestKey = "refma.shared.import.manifest"
      let defaults = UserDefaults(suiteName: appGroupId)

      func containerURL() -> URL? {
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupId)
      }

      switch call.method {
      case "getManifest":
        guard let defaults = defaults,
              let container = containerURL() else {
          result([])
          return
        }
        let manifest = defaults.array(forKey: manifestKey) as? [[String: Any]] ?? []
        let withPaths = manifest.compactMap { entry -> [String: Any]? in
          guard let rel = entry["relativePath"] as? String else { return nil }
          let fileURL = container.appendingPathComponent(rel)
          if !FileManager.default.fileExists(atPath: fileURL.path) { return nil }
          var out = entry
          out["filePath"] = fileURL.path
          return out
        }
        result(withPaths)
      case "clearManifest":
        defaults?.set([], forKey: manifestKey)
        defaults?.synchronize()
        result(true)
      case "deleteSharedFiles":
        guard let args = call.arguments as? [String] else {
          result(false)
          return
        }
        for path in args {
          try? FileManager.default.removeItem(atPath: path)
        }
        if let container = containerURL() {
          let inboxURL = container.appendingPathComponent(inboxFolder, isDirectory: true)
          if let items = try? FileManager.default.contentsOfDirectory(atPath: inboxURL.path),
             items.isEmpty {
            try? FileManager.default.removeItem(at: inboxURL)
          }
        }
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let sharedTagsChannel = FlutterMethodChannel(
      name: "refma/shared_tags",
      binaryMessenger: controller.binaryMessenger
    )
    sharedTagsChannel.setMethodCallHandler { (call, result) in
      let appGroupId = "group.app.greenmonster.photoreferencemanager"
      let tagsKey = "refma.shared.tags.json"
      let defaults = UserDefaults(suiteName: appGroupId)

      switch call.method {
      case "setTagsJson":
        guard let json = call.arguments as? String else {
          result(false)
          return
        }
        defaults?.set(json, forKey: tagsKey)
        defaults?.synchronize()
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let sharedFoldersChannel = FlutterMethodChannel(
      name: "refma/shared_folders",
      binaryMessenger: controller.binaryMessenger
    )
    sharedFoldersChannel.setMethodCallHandler { (call, result) in
      let appGroupId = "group.app.greenmonster.photoreferencemanager"
      let foldersKey = "refma.shared.folders.json"
      let defaults = UserDefaults(suiteName: appGroupId)

      switch call.method {
      case "setFoldersJson":
        guard let json = call.arguments as? String else {
          result(false)
          return
        }
        defaults?.set(json, forKey: foldersKey)
        defaults?.synchronize()
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    
    // Устанавливаем черный фон для всего окнаr
    window?.backgroundColor = UIColor.black

    GeneratedPluginRegistrant.register(with: self)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func saveImageToPhotoLibrary(_ fileURL: URL, result: @escaping FlutterResult) {
    let library = PHPhotoLibrary.shared()
    let performSave: () -> Void = {
      library.performChanges({
        PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: fileURL)
      }) { success, error in
        DispatchQueue.main.async {
          if success {
            result(true)
          } else {
            result(self.photoLibraryExportError(error))
          }
        }
      }
    }
    func denied() {
      DispatchQueue.main.async {
        result(FlutterError(code: "permission_denied", message: "Allow Refma to add images to your photo library.", details: nil))
      }
    }
    if #available(iOS 14, *) {
      switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
      case .authorized, .limited:
        performSave()
      case .notDetermined:
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { newStatus in
          if newStatus == .authorized || newStatus == .limited {
            performSave()
          } else {
            denied()
          }
        }
      default:
        denied()
      }
    } else {
      switch PHPhotoLibrary.authorizationStatus() {
      case .authorized:
        performSave()
      case .notDetermined:
        PHPhotoLibrary.requestAuthorization { newStatus in
          if newStatus == .authorized {
            performSave()
          } else {
            denied()
          }
        }
      default:
        denied()
      }
    }
  }

  private func photoLibraryExportError(_ error: Error?) -> FlutterError {
    let message = error?.localizedDescription ?? "Could not save this image."
    return FlutterError(
      code: isOutOfSpace(error as NSError?) ? "insufficient_storage" : "export_failed",
      message: message,
      details: nil
    )
  }

  /// PhotoKit commonly wraps the filesystem error in NSUnderlyingErrorKey, so
  /// inspect that chain rather than treating every failed transaction alike.
  private func isOutOfSpace(_ error: NSError?) -> Bool {
    guard let error else { return false }
    if error.domain == NSCocoaErrorDomain &&
        error.code == CocoaError.Code.fileWriteOutOfSpace.rawValue {
      return true
    }
    if error.domain == NSPOSIXErrorDomain && error.code == 28 { // ENOSPC
      return true
    }
    return isOutOfSpace(error.userInfo[NSUnderlyingErrorKey] as? NSError)
  }

  /// Reads AVFoundation's field of view for each concrete capture device. The
  /// camera plugin exposes these same `uniqueID` values to Dart, so a record
  /// can never be accidentally applied to a different module.
  private func readCameraCalibrations() -> [[String: Any]] {
    var deviceTypes: [AVCaptureDevice.DeviceType] = [
      .builtInWideAngleCamera,
      .builtInTelephotoCamera,
    ]
    if #available(iOS 13.0, *) {
      deviceTypes.append(.builtInUltraWideCamera)
    }
    let discovery = AVCaptureDevice.DiscoverySession(
      deviceTypes: deviceTypes,
      mediaType: .video,
      position: .unspecified
    )
    return discovery.devices.compactMap { device in
      let horizontalDegrees = Double(device.activeFormat.videoFieldOfView)
      guard horizontalDegrees > 0, horizontalDegrees < 180 else { return nil }
      let dimensions = CMVideoFormatDescriptionGetDimensions(
        device.activeFormat.formatDescription
      )
      guard dimensions.width > 0, dimensions.height > 0 else { return nil }
      let horizontalRadians = horizontalDegrees * .pi / 180
      let verticalRadians = 2 * atan(
        tan(horizontalRadians / 2) * Double(dimensions.height) / Double(dimensions.width)
      )
      let verticalDegrees = verticalRadians * 180 / .pi
      // Convert native measured horizontal FOV into a 36 mm-frame equivalent.
      // This is a view-angle equivalence, not a hard-coded phone focal length.
      let equivalent = 36 / (2 * tan(horizontalRadians / 2))
      guard equivalent > 0, verticalDegrees > 0 else { return nil }
      return [
        "moduleName": device.uniqueID,
        "deviceModel": deviceModelIdentifier(),
        "source": "AVCaptureDevice.activeFormat.videoFieldOfView",
        "horizontalDegrees": horizontalDegrees,
        "verticalDegrees": verticalDegrees,
        "minimumEquivalentFocalLengthMm": equivalent,
        "maximumEquivalentFocalLengthMm": equivalent,
      ]
    }
  }

  private func deviceModelIdentifier() -> String {
    var system = utsname()
    uname(&system)
    return withUnsafePointer(to: &system.machine) {
      $0.withMemoryRebound(to: CChar.self, capacity: 1) {
        String(cString: $0)
      }
    }
  }
}

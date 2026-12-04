import Flutter
import Photos
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    let galleryChannel = FlutterMethodChannel(
      name: "vn.austec.smarthome/gallery",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    )
    galleryChannel.setMethodCallHandler { [weak self] call, result in
      if call.method == "saveImageToGallery" {
        self?.handleSaveImageToGallery(call: call, result: result)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func handleSaveImageToGallery(call: FlutterMethodCall, result: @escaping FlutterResult) {
    guard
      let args = call.arguments as? [String: Any],
      let typedData = args["bytes"] as? FlutterStandardTypedData
    else {
      result(FlutterError(code: "INVALID_ARGS", message: "Thiếu dữ liệu ảnh để lưu.", details: nil))
      return
    }

    let imageData = typedData.data
    let fileName = (args["fileName"] as? String) ?? "austec_capture.jpg"

    let performSave = {
      PHPhotoLibrary.shared().performChanges({
        let creationRequest = PHAssetCreationRequest.forAsset()
        let options = PHAssetResourceCreationOptions()
        options.originalFilename = fileName
        creationRequest.addResource(with: .photo, data: imageData, options: options)
      }) { success, error in
        DispatchQueue.main.async {
          if success {
            result("Photos/\(fileName)")
          } else {
            result(
              FlutterError(
                code: "SAVE_FAILED",
                message: error?.localizedDescription ?? "Không thể lưu ảnh vào Thư viện Ảnh.",
                details: nil
              )
            )
          }
        }
      }
    }

    if #available(iOS 14, *) {
      PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
        if status == .authorized || status == .limited {
          performSave()
        } else {
          DispatchQueue.main.async {
            result(
              FlutterError(
                code: "PERMISSION_DENIED",
                message: "Chưa được cấp quyền lưu ảnh vào Thư viện Ảnh (Photos).",
                details: nil
              )
            )
          }
        }
      }
    } else {
      PHPhotoLibrary.requestAuthorization { status in
        if status == .authorized {
          performSave()
        } else {
          DispatchQueue.main.async {
            result(
              FlutterError(
                code: "PERMISSION_DENIED",
                message: "Chưa được cấp quyền lưu ảnh vào Thư viện Ảnh (Photos).",
                details: nil
              )
            )
          }
        }
      }
    }
  }
}

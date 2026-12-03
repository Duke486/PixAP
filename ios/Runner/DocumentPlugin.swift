import Flutter
import Foundation
import Photos
import PixAPCore

/// Legacy Flutter channel bridge kept ONLY for `LazyFlutterNovelPresenter` (saving novel images
/// until P5), delegating directly to `PixAPCore.PhotosAlbumSaver` (which fixes the `/` path bug!).
struct DocumentPlugin {
    static func bind(_ engineBridge: FlutterImplicitEngineBridge) {
        bindMessenger(engineBridge.applicationRegistrar.messenger())
    }

    static func bindMessenger(_ messenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(name: "com.perol.dev/save", binaryMessenger: messenger)
        channel.setMethodCallHandler { call, result in
            switch call.method {
            case "save":
                guard let args = call.arguments as? [String: Any],
                      let data = args["data"] as? FlutterStandardTypedData,
                      let name = args["name"] as? String else {
                    result(false)
                    return
                }
                let album = name.contains("sanity") ? "pxez_sanity" : "pxez"
                Task {
                    do {
                        try await PhotosAlbumSaver.saveImageData(Data(data.data), fileName: name, albumName: album)
                        await MainActor.run { result(true) }
                    } catch {
                        await MainActor.run { result(false) }
                    }
                }
            case "permissionStatus":
                let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
                result(status == .authorized || status == .limited)
            case "requestPermission":
                PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                    DispatchQueue.main.async {
                        result(status == .authorized || status == .limited)
                    }
                }
            default:
                result(false)
            }
        }
    }
}

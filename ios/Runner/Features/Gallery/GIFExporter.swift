import ImageIO
import Photos
import UIKit
import UniformTypeIdentifiers

enum GIFExporter {
    static func save(
        path: String,
        delay: Int,
        delayArray: [Int]? = nil,
        message: String,
        completion: @escaping (Result<String, Error>) -> Void
    ) {
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".gif")
        do {
            let frames = try FileManager.default.contentsOfDirectory(atPath: path).sorted {
                $0.localizedStandardCompare($1) == .orderedAscending
            }.compactMap { UIImage(contentsOfFile: (path as NSString).appendingPathComponent($0))?.cgImage }
            guard !frames.isEmpty, let dest = CGImageDestinationCreateWithURL(
                output as CFURL, UTType.gif.identifier as CFString, frames.count, nil
            ) else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary:
                [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
            for (idx, frame) in frames.enumerated() {
                let frameDelay = (delayArray?.indices.contains(idx) == true ? delayArray![idx] : delay)
                let sec = max(0.02, Double(frameDelay) / 1000.0)
                CGImageDestinationAddImage(dest, frame, [kCGImagePropertyGIFDictionary: [
                    kCGImagePropertyGIFUnclampedDelayTime: sec,
                    kCGImagePropertyGIFDelayTime: sec,
                ]] as CFDictionary)
            }
            guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
        } catch {
            completion(.failure(error))
            return
        }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "title == %@", "pxez")
        let album = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .any, options: options).firstObject
        PHPhotoLibrary.shared().performChanges {
            let change = album.flatMap { PHAssetCollectionChangeRequest(for: $0) }
                ?? PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: "pxez")
            if let asset = PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: output)?.placeholderForCreatedAsset {
                change.addAssets([asset] as NSArray)
            }
        } completionHandler: { saved, error in
            DispatchQueue.main.async {
                if saved {
                    if let window = AppRootCoordinator.visibleViewController()?.view.window {
                        NativeHUD.showSuccess(message, in: window)
                    }
                    completion(.success(output.path))
                } else {
                    completion(.failure(error ?? CocoaError(.fileWriteUnknown)))
                }
            }
        }
    }
}

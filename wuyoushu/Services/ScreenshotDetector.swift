import Foundation
import Photos
import UIKit

final class ScreenshotDetector {
    static let shared = ScreenshotDetector()

    private let lastBackgroundKey = "lastBackgroundTimestamp"
    private let enabledKey = "screenshotDetectionEnabled"

    private init() {}

    var isEnabled: Bool {
        get {
            if UserDefaults.standard.object(forKey: enabledKey) == nil {
                return true
            }
            return UserDefaults.standard.bool(forKey: enabledKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    /// Call when app enters background
    func recordBackgroundTime() {
        UserDefaults.standard.set(Date(), forKey: lastBackgroundKey)
    }

    /// 检测结果：图片本体 + 相册里的唯一标识。
    /// 标识用来去重 —— 同一张截图不能每次切回前台都重新识别一遍。
    struct DetectedScreenshot {
        let image: UIImage
        let identifier: String
    }

    /// Check for new screenshots taken while app was in background.
    /// Returns the latest screenshot image if found, nil otherwise.
    func checkForNewScreenshot() async -> UIImage? {
        await latestScreenshot()?.image
    }

    /// 同 `checkForNewScreenshot()`，额外带上 assets 的 localIdentifier。
    func latestScreenshot() async -> DetectedScreenshot? {
        guard isEnabled else { return nil }

        let status = PHPhotoLibrary.authorizationStatus()
        guard status == .authorized || status == .limited else { return nil }

        guard let lastTime = UserDefaults.standard.object(forKey: lastBackgroundKey) as? Date else {
            return nil
        }

        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(
            format: "creationDate > %@ AND mediaSubtype & %d != 0",
            lastTime as NSDate,
            PHAssetMediaSubtype.photoScreenshot.rawValue
        )
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetchOptions.fetchLimit = 1

        let assets = PHAsset.fetchAssets(with: .image, options: fetchOptions)
        guard let asset = assets.firstObject else { return nil }
        guard let image = await loadImage(from: asset) else { return nil }

        return DetectedScreenshot(image: image, identifier: asset.localIdentifier)
    }

    // MARK: - 已处理过的截图

    private let processedKey = "processedScreenshotIDs"
    private let processedLimit = 40

    /// 这张截图是不是已经识别过了。
    func hasProcessed(_ identifier: String) -> Bool {
        processedIdentifiers().contains(identifier)
    }

    /// 标记已处理。只保留最近 40 条，避免 UserDefaults 无限膨胀。
    func markProcessed(_ identifier: String) {
        var identifiers = processedIdentifiers()
        guard !identifiers.contains(identifier) else { return }
        identifiers.append(identifier)
        if identifiers.count > processedLimit {
            identifiers = Array(identifiers.suffix(processedLimit))
        }
        UserDefaults.standard.set(identifiers, forKey: processedKey)
    }

    private func processedIdentifiers() -> [String] {
        UserDefaults.standard.stringArray(forKey: processedKey) ?? []
    }

    func requestAuthorization() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    private func loadImage(from asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat
            options.isNetworkAccessAllowed = true
            options.isSynchronous = false

            let targetSize = CGSize(width: asset.pixelWidth, height: asset.pixelHeight)
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: targetSize,
                contentMode: .default,
                options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}

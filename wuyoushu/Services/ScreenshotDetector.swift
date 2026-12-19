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

    /// 一次扫描的结果。以前只返回 UIImage?，失败原因全被吞掉，
    /// 于是「没授权」「没有新截图」「图片读不出来」在用户眼里长得一模一样。
    enum ScanOutcome {
        case screenshot(DetectedScreenshot)
        case disabled
        case permissionDenied
        case nothingNew
    }

    /// Check for new screenshots taken while app was in background.
    /// Returns the latest screenshot image if found, nil otherwise.
    func checkForNewScreenshot() async -> UIImage? {
        if case .screenshot(let shot) = await scanLatestScreenshot() {
            return shot.image
        }
        return nil
    }

    /// 同 `checkForNewScreenshot()`，额外带上 assets 的 localIdentifier。
    func latestScreenshot() async -> DetectedScreenshot? {
        if case .screenshot(let shot) = await scanLatestScreenshot() {
            return shot
        }
        return nil
    }

    /// 取「上次离开 App 之后」新产生的截图。
    ///
    /// 这里刻意**不用** predicate 里的 `mediaSubtype & %d` 位运算：
    /// Photos 对位运算的支持随系统版本变化，一旦不支持，fetch 会静默返回空，
    /// 表现就是「截了图但永远没反应」。改成按时间多取几张、在内存里筛截图类型。
    func scanLatestScreenshot(now: Date = Date()) async -> ScanOutcome {
        guard isEnabled else { return .disabled }

        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status == .notDetermined { return .nothingNew }
        guard status == .authorized || status == .limited else { return .permissionDenied }

        // 首次使用还没有后台时间戳（比如装完直接从桌面打开就来试），
        // 这时退回「最近 3 分钟」，否则第一次永远不触发。
        let since = (UserDefaults.standard.object(forKey: lastBackgroundKey) as? Date)
            ?? now.addingTimeInterval(-180)

        let fetchOptions = PHFetchOptions()
        fetchOptions.predicate = NSPredicate(format: "creationDate > %@", since as NSDate)
        fetchOptions.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        // 多取几张：中间可能夹着普通照片，真正的截图不一定排第一。
        fetchOptions.fetchLimit = 8

        let assets = PHAsset.fetchAssets(with: .image, options: fetchOptions)
        var candidate: PHAsset?
        assets.enumerateObjects { asset, _, stop in
            guard asset.mediaSubtypes.contains(.photoScreenshot) else { return }
            candidate = asset
            stop.pointee = true
        }

        guard let asset = candidate, let image = await loadImage(from: asset) else {
            return .nothingNew
        }
        return .screenshot(DetectedScreenshot(image: image, identifier: asset.localIdentifier))
    }

    /// 相册权限是不是被用户拒了。用来决定要不要提示去设置里打开。
    var isPermissionDenied: Bool {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return status == .denied || status == .restricted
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

    /// 从相册读原图。
    ///
    /// `requestImage` 的回调**可能来两次**：iCloud 上的图会先给一张缩略图，
    /// 再给原图。以前每次回调都 resume continuation，第二次直接触发
    /// "SWIFT TASK CONTINUATION MISUSE" 把 App 崩掉 —— 截图在 iCloud 里时必现。
    /// 现在：只接受非 degraded 的最终结果，并且用锁保证只 resume 一次。
    private func loadImage(from asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let lock = NSLock()
            var didResume = false
            let finish: (UIImage?) -> Void = { image in
                lock.lock()
                defer { lock.unlock() }
                guard !didResume else { return }
                didResume = true
                continuation.resume(returning: image)
            }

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
            ) { image, info in
                let info = info ?? [:]
                if let cancelled = info[PHImageCancelledKey] as? Bool, cancelled {
                    finish(nil)
                    return
                }
                if info[PHImageErrorKey] != nil {
                    finish(nil)
                    return
                }
                // 缩略图先到，等原图；拿缩略图做 OCR 只会认错字。
                if let degraded = info[PHImageResultIsDegradedKey] as? Bool, degraded {
                    return
                }
                finish(image)
            }
        }
    }
}

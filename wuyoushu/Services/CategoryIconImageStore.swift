import UIKit

/// 自传分类图标的落盘与压缩。
///
/// 只存一张方形缩略图（240pt 以内），既省空间也避免用户传了 4000px 的截图
/// 之后列表滚动卡顿。读不到文件就当作没设过，自动退回线条图标。
enum CategoryIconImageStore {

    private static let folderName = "CategoryIcons"
    private static let maxSide: CGFloat = 240

    private static var directory: URL? {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        guard let base else { return nil }
        let url = base.appendingPathComponent(folderName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    /// 保存并返回文件名（不含路径）。失败返回 nil，调用方按「没设置」处理。
    static func save(_ image: UIImage) -> String? {
        guard let directory else { return nil }
        let square = squareCropped(image, maxSide: maxSide)
        guard let data = square.jpegData(compressionQuality: 0.86) else { return nil }
        let name = UUID().uuidString + ".jpg"
        let url = directory.appendingPathComponent(name)
        do {
            try data.write(to: url, options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    static func image(named name: String?) -> UIImage? {
        guard let name, !name.isEmpty, let directory else { return nil }
        let url = directory.appendingPathComponent(name)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    static func delete(named name: String?) {
        guard let name, !name.isEmpty, let directory else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }

    /// 居中裁成正方形再缩到 maxSide —— 不裁的话，长截图塞进方框会被拉扁。
    private static func squareCropped(_ image: UIImage, maxSide: CGFloat) -> UIImage {
        let side = min(image.size.width, image.size.height)
        guard side > 0 else { return image }

        let originX = (image.size.width - side) / 2
        let originY = (image.size.height - side) / 2
        let cropRect = CGRect(x: originX, y: originY, width: side, height: side)
            .applying(scaleTransform(for: image))

        guard let cgImage = image.cgImage?.cropping(to: cropRect) else { return image }
        let cropped = UIImage(cgImage: cgImage, scale: image.scale, orientation: image.imageOrientation)

        let target = min(maxSide, side)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: target, height: target))
        return renderer.image { _ in
            cropped.draw(in: CGRect(x: 0, y: 0, width: target, height: target))
        }
    }

    /// 裁剪要按像素算，而 image.size 是点 —— 有 scale 的图不换算会裁歪。
    private static func scaleTransform(for image: UIImage) -> CGAffineTransform {
        guard let cgImage = image.cgImage else { return .identity }
        let scaleX = CGFloat(cgImage.width) / max(image.size.width, 1)
        let scaleY = CGFloat(cgImage.height) / max(image.size.height, 1)
        return CGAffineTransform(scaleX: scaleX, y: scaleY)
    }
}

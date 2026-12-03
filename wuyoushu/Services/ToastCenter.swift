import SwiftUI

/// 全局轻提示。
///
/// 存在的理由：很多编辑页保存成功后直接 `dismiss()`，用户只看到页面消失，
/// 分不清「保存成功」和「误触返回」。所有保存动作都往这里丢一句话，
/// 由根视图统一渲染，不依赖具体页面是否还在屏幕上。
///
/// 刻意不加 @MainActor —— 调用点是普通的同步方法，加了反而到处要 await；
/// 内部自己保证在主线程改状态。
final class ToastCenter: ObservableObject {
    static let shared = ToastCenter()

    @Published private(set) var message: String?

    private var dismissWork: DispatchWorkItem?

    private init() {}

    func show(_ text: String, duration: TimeInterval = 1.6) {
        if Thread.isMainThread {
            apply(text, duration: duration)
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.apply(text, duration: duration)
            }
        }
    }

    /// 保存类操作统一入口：写库成功才提示。
    func saved(_ what: String = "已保存") {
        show(what)
    }

    private func apply(_ text: String, duration: TimeInterval) {
        dismissWork?.cancel()
        message = text

        let work = DispatchWorkItem { [weak self] in
            self?.message = nil
        }
        dismissWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}

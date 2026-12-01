import Foundation
import UIKit
import Vision

/// 用系统 Vision 做离线文字识别，再把识别结果按「行」拼回去，交给 BillTextParser 解析。
/// 全程不联网，图片不出手机。
enum BillOCRService {

    static func recognizeText(in image: UIImage) async -> String {
        guard let cgImage = image.cgImage else { return "" }

        let orientation = cgImageOrientation(image.imageOrientation)

        return await withCheckedContinuation { (continuation: CheckedContinuation<String, Never>) in
            let guardBox = ResumeGuard(continuation)

            let request = VNRecognizeTextRequest { request, _ in
                let observations = (request.results as? [VNRecognizedTextObservation]) ?? []
                guardBox.finish(with: assemble(observations))
            }
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.recognitionLanguages = ["zh-Hans", "en-US"]

            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
                    try handler.perform([request])
                } catch {
                    guardBox.finish(with: "")
                }
            }
        }
    }

    /// 把零散的文字块按纵坐标聚成「行」，同一行内按横坐标从左到右拼接。
    private static func assemble(_ observations: [VNRecognizedTextObservation]) -> String {
        guard !observations.isEmpty else { return "" }

        struct Piece {
            let text: String
            let minX: CGFloat
            let midY: CGFloat
            let height: CGFloat
        }

        var pieces: [Piece] = []
        for observation in observations {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let box = observation.boundingBox
            pieces.append(
                Piece(
                    text: text,
                    minX: box.minX,
                    midY: box.midY,
                    height: box.height
                )
            )
        }
        guard !pieces.isEmpty else { return "" }

        // Vision 的坐标系原点在左下，纵坐标大的在上面
        pieces.sort { $0.midY > $1.midY }

        var lines: [[Piece]] = []
        for piece in pieces {
            let threshold = max(piece.height, 0.008) * 0.6
            if var last = lines.last, let anchor = last.first,
               abs(anchor.midY - piece.midY) <= max(threshold, anchor.height * 0.6) {
                last.append(piece)
                lines[lines.count - 1] = last
            } else {
                lines.append([piece])
            }
        }

        return lines
            .map { line in
                line.sorted { $0.minX < $1.minX }
                    .map { $0.text }
                    .joined(separator: " ")
            }
            .joined(separator: "\n")
    }

    private static func cgImageOrientation(_ orientation: UIImage.Orientation) -> CGImagePropertyOrientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }
}

/// 包一层，确保 continuation 只被 resume 一次（Vision 回调与抛错可能都触发）。
private final class ResumeGuard {
    private var continuation: CheckedContinuation<String, Never>?
    private let lock = NSLock()

    init(_ continuation: CheckedContinuation<String, Never>) {
        self.continuation = continuation
    }

    func finish(with text: String) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()

        pending?.resume(returning: text)
    }
}

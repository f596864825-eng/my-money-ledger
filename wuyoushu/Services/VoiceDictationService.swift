import Foundation
import AVFoundation
import Speech

/// 实时语音转文字（系统 Speech 框架）。
/// 只负责「听 → 文字」，不关心账单业务；解析在 `VoiceBillParser` 里做。
///
/// 注意：所有 `@Published` 都切回主线程再改，避免后台识别线程直接动 UI 状态。
final class VoiceDictationService: ObservableObject {
    @Published private(set) var transcript: String = ""
    @Published private(set) var isRecording: Bool = false
    /// 0...1 的麦克风音量，用来画跳动的波形
    @Published private(set) var level: Float = 0
    @Published private(set) var errorMessage: String?

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var isTapInstalled = false
    private var isStopping = false
    private var hasFinished = false
    private var stopWorkItem: DispatchWorkItem?

    var isSupported: Bool { recognizer?.isAvailable ?? false }

    /// 视图被移走时兜底关掉音频，避免麦克风一直占用。
    deinit {
        stopWorkItem?.cancel()
        stopWorkItem = nil
        if engine.isRunning {
            engine.stop()
        }
        if isTapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }
        task?.cancel()
        request?.endAudio()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - 权限

    func requestPermission() async -> Bool {
        let speechGranted = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status == .authorized)
            }
        }
        guard speechGranted else { return false }

        let micGranted = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        return micGranted
    }

    // MARK: - 录音

    func start() {
        guard !isRecording else { return }
        guard let recognizer = recognizer, recognizer.isAvailable else {
            errorMessage = "语音识别暂时不可用，请检查网络后再试。"
            return
        }

        stopWorkItem?.cancel()
        stopWorkItem = nil
        reset()

        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            errorMessage = "麦克风打开失败：\(error.localizedDescription)"
            return
        }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        self.request = request

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            errorMessage = "没有检测到可用的麦克风。"
            self.request = nil
            deactivateSession()
            return
        }

        if isTapInstalled {
            input.removeTap(onBus: 0)
            isTapInstalled = false
        }

        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request.append(buffer)
            let power = VoiceDictationService.normalizedPower(of: buffer)
            DispatchQueue.main.async {
                self?.level = power
            }
        }
        isTapInstalled = true

        engine.prepare()
        do {
            try engine.start()
        } catch {
            teardownAudio()
            errorMessage = "麦克风启动失败：\(error.localizedDescription)"
            deactivateSession()
            return
        }

        hasFinished = false
        isStopping = false
        isRecording = true

        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self = self else { return }

                if let result = result {
                    let text = result.bestTranscription.formattedString
                    if !text.isEmpty {
                        self.transcript = text
                    }
                    if result.isFinal {
                        self.finish()
                    }
                }
                if error != nil {
                    self.finish()
                }
            }
        }
    }

    /// 停止录音：先把缓冲区收尾，等最后一版识别结果，1.2 秒还没等到就强制结束。
    func stop() {
        guard isRecording, !isStopping else { return }
        isStopping = true
        request?.endAudio()

        stopWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.finish()
        }
        stopWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: workItem)
    }

    func reset() {
        transcript = ""
        errorMessage = nil
        level = 0
    }

    // MARK: - 收尾

    private func finish() {
        guard !hasFinished else { return }
        hasFinished = true
        stopWorkItem?.cancel()
        stopWorkItem = nil

        let hadText = !transcript.isEmpty

        isRecording = false
        isStopping = false
        level = 0

        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil

        teardownAudio()
        deactivateSession()

        if !hadText {
            errorMessage = "没有听到声音，点麦克风再说一次吧。"
        }
    }

    private func teardownAudio() {
        if engine.isRunning {
            engine.stop()
        }
        if isTapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            isTapInstalled = false
        }
    }

    private func deactivateSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - 音量

    private static func normalizedPower(of buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0] else { return 0 }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return 0 }

        var sum: Float = 0
        for index in 0..<frames {
            let sample = channel[index]
            sum += sample * sample
        }
        let rms = sqrt(sum / Float(frames))
        let decibels = 20 * log10(max(rms, 0.000_01))
        let normalized = (decibels + 50) / 50
        return max(0, min(1, normalized))
    }
}

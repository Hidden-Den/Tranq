import Foundation
import AVFoundation

protocol AudioRecording: AnyObject {
    func start(onMeter: @escaping (_ powerDb: Float, _ elapsed: TimeInterval) -> Void) -> Bool
    func stop() -> AudioRecorder.Recording?
}

extension AudioRecorder: AudioRecording {}

/// Всё внешнее, с чем работает диктовка: микрофон, конвейер, вставка, рамка и звуки. В тестах подменяется.
struct DictationEnvironment {
    typealias PipelineResult = Result<TranscriptionPipeline.Output, TranscriptionPipeline.Failure>

    var recorder: AudioRecording = AudioRecorder()
    var microphoneStatus: () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) }
    var requestMicrophone: (@escaping (Bool) -> Void) -> Void = { completion in
        AVCaptureDevice.requestAccess(for: .audio) { granted in DispatchQueue.main.async { completion(granted) } }
    }
    /// Заранее поднимает модели, чтобы распознавание и очистка стартовали без загрузки.
    var prewarm: () -> Void = {
        SpeechRecognizerFactory.current()?.prewarm()
        ThoughtSynthesizer.shared.prewarmConnection(for: VoiceIntelligenceSettings.shared.engine)
    }
    var captureFocus: () -> FocusSnapshot? = { InsertionService.shared.captureFocus() }
    var run: (TranscriptionPipeline.Job, _ onCleaning: @escaping () -> Void, _ completion: @escaping (PipelineResult) -> Void) -> Void = { job, onCleaning, completion in
        TranscriptionPipeline.shared.run(job, onStageTwoStarted: onCleaning, progress: { _ in }, completion: completion)
    }
    /// Вставляет текст или кладёт его в буфер, если авто-вставка выключена. Ответ на главном потоке.
    var insert: (_ text: String, _ target: FocusSnapshot?, _ completion: @escaping (InsertionResult) -> Void) -> Void = { text, target, completion in
        InsertionService.shared.paste(text: text, target: target, autoPasteEnabled: AppPreferences.shared.autoPasteEnabled) { result in
            DispatchQueue.main.async { completion(result) }
        }
    }
    var beginHighlight: () -> Void = { WindowHighlightManager.beginTracking() }
    var pinHighlight: (pid_t) -> Void = { WindowHighlightManager.pinTracking(to: $0) }
    var endHighlight: () -> Void = { WindowHighlightManager.endTracking() }
    var playStart: () -> Void = { SoundEffect.playStart() }
    var playSuccess: () -> Void = { SoundEffect.playSuccess() }
    var playCancel: () -> Void = { SoundEffect.playCancel() }
    var playWarning: () -> Void = { SoundEffect.playWarning() }
}

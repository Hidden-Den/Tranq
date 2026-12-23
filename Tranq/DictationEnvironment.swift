import Foundation
import AVFoundation
import ApplicationServices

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
    // Правка выделенного
    /// Почему правку нельзя начать, ещё до чтения выделения.
    var editRefusal: () -> EditRefusal? = {
        if !AXIsProcessTrusted() { return .noAccess }
        return SelectionEditor.configuredBackend() == nil ? .notConfigured : nil
    }
    var readSelection: @MainActor (FocusSnapshot) async -> Result<SelectedText, EditRefusal> = { await SelectionService().read($0) }
    var recognizeCommand: (URL, TimeInterval) async -> String? = { url, duration in
        await withCheckedContinuation { continuation in
            TranscriptionPipeline.shared.recognizeCommand(url: url, duration: duration) { continuation.resume(returning: $0) }
        }
    }
    var edit: (_ text: String, _ command: String) async throws -> String = { text, command in
        guard let backend = SelectionEditor.configuredBackend() else { throw CleanupBackendError.unavailable }
        return try await SelectionEditor.edit(text, command: command, backend: backend)
    }
    var compose: (_ request: String) async throws -> String = { request in
        guard let backend = SelectionEditor.configuredBackend() else { throw CleanupBackendError.unavailable }
        return try await TextComposer.compose(request, backend: backend)
    }
    var presentEdit: @MainActor (EditProposal, @escaping (EditOutcome) -> Void) -> Void = { proposal, onClose in
        EditCardPresenter.shared.present(proposal, replace: { await SelectionService().replace(proposal.selection, with: $0) }, onClose: onClose)
    }
    var dismissEdit: @MainActor () -> Void = { EditCardPresenter.shared.dismiss() }
    var copy: (String) -> Void = { InsertionService.shared.copyToPasteboard(text: $0, markTransient: false) }

    var beginHighlight: () -> Void = { WindowHighlightManager.beginTracking() }
    var pinHighlight: (pid_t) -> Void = { WindowHighlightManager.pinTracking(to: $0) }
    var endHighlight: () -> Void = { WindowHighlightManager.endTracking() }
    var playStart: () -> Void = { SoundEffect.playStart() }
    var playSuccess: () -> Void = { SoundEffect.playSuccess() }
    var playCancel: () -> Void = { SoundEffect.playCancel() }
    var playWarning: () -> Void = { SoundEffect.playWarning() }
}

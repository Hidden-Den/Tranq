import Foundation
import AVFoundation
import AppKit

// MARK: - Кастомная акустическая айдентика
struct SoundEffect {
    static func playStart() { LuxurySoundSynth.shared.playStart() }
    static func playSuccess() { LuxurySoundSynth.shared.playSuccess() }
    static func playCancel() { LuxurySoundSynth.shared.playCancel() }
    static func playCopy() { LuxurySoundSynth.shared.playCopy() }
    static func playDelete() { LuxurySoundSynth.shared.playDelete() }
    static func playWarning() { LuxurySoundSynth.shared.playWarning() }
}

/// Координатор диктовки: запись, запуск конвейера и вставка результата.
///
/// Состояние окошка живёт в `DictationOverlay`, индикатор громкости — в `RecordingMeter`,
/// история — в `HistoryStore`, воспроизведение — в `PlaybackController`.
/// Все методы вызываются с главного потока.
final class AudioCapture: ObservableObject {
    static let shared: AudioCapture = {
        TempFiles.purgeStale()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.5) {
            UpdateService.shared.checkUpdates()
        }
        return AudioCapture(environment: DictationEnvironment(), overlay: .shared)
    }()

    @Published var isRecording = false

    private let environment: DictationEnvironment
    private let overlay: DictationOverlay
    /// Номер текущей записи в окошке.
    private var session = 0
    private let contextCapture = DictationContextCapture()
    private let history = HistoryStore.shared
    private var escMonitor: Any?
    /// Помнит, что «ИИ не настроен» уже показано в этом запуске.
    private var fallbackNoticeThrottle = FallbackNoticeThrottle()

    /// Правка выделенного: от нажатия сочетания до окна с результатом.
    private enum EditStage {
        case none
        /// Читается выделение. Запись могла уже идти как диктовка, если модификатор нажали вторым.
        case reading(UUID)
        case recording(SelectedText)
        case processing(Task<Void, Never>)
    }
    private var editStage = EditStage.none
    private var isEditing: Bool { if case .none = editStage { return false } else { return true } }

    init(environment: DictationEnvironment, overlay: DictationOverlay) {
        self.environment = environment
        self.overlay = overlay
    }

    // MARK: - Запись

    func toggleRecording() {
        if isRecording { stopRecording() } else { startRecording() }
    }

    func startRecording() {
        guard !isRecording else { return }
        // Новая диктовка важнее незаконченной правки: исходный текст в ней не тронут
        if case .recording = editStage {} else { abandonEdit() }
        MainActor.assumeIsolated { environment.dismissEdit() }

        switch environment.microphoneStatus() {
        case .notDetermined:
            environment.requestMicrophone { [weak self] granted in
                if granted { self?.startRecording() } else { self?.failToStart(.microphoneDenied) }
            }
            return
        case .denied, .restricted:
            failToStart(.microphoneDenied)
            return
        case .authorized:
            break
        @unknown default:
            break
        }

        let meter = RecordingMeter.shared
        meter.reset()
        guard environment.recorder.start(onMeter: { power, elapsed in
            meter.push(averagePowerDb: power, elapsed: elapsed)
            OverlayPanelManager.shared.keepFront()
        }) else {
            failToStart(.recordingFailed)
            return
        }

        isRecording = true
        beginDictationContext()
        environment.playStart()
        AppLogger.shared.info("Recording", "Запись началась", details: "режим: \(HotKeySettings.shared.mode == .pushToTalk ? "рация" : "переключатель")")
        environment.prewarm()

        removeEscMonitor()
        escMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 53 { DispatchQueue.main.async { self?.cancelRecording() } }
        }
        environment.beginHighlight()
    }

    /// Запись не началась: окошко говорит почему. Рамка прошлой записи снимается, её окошко уже занято.
    private func failToStart(_ result: OverlayResult) {
        AppLogger.shared.warn("Recording", "Запись не началась", details: result.title)
        editStage = .none
        environment.playWarning()
        environment.endHighlight()
        overlay.fail(result)
    }

    // MARK: - Правка выделенного

    /// Нажато сочетание правки. Если запись уже идёт, она становится командой.
    func startEditing() {
        guard !isEditing || !isRecording else { return }
        abandonEdit()
        MainActor.assumeIsolated { environment.dismissEdit() }
        if let refusal = environment.editRefusal() { return refuseEdit(refusal) }
        guard let target = environment.captureFocus() else { return refuseEdit(.nothingSelected) }
        let attempt = UUID()
        editStage = .reading(attempt)
        if isRecording { overlay.setRule(Self.editLabel, for: session) }
        Task { @MainActor [weak self] in
            guard let answer = await self?.environment.readSelection(target), let self else { return }
            // Клавишу уже отпустили или нажали снова
            guard case .reading(attempt) = self.editStage else { return }
            switch answer {
            case .failure(.nothingSelected):
                AppLogger.shared.info("Edit", "Выделения нет, пишется просьба", details: target.appName)
                self.recordCommand(for: .cursor(in: target))
            case .failure(let refusal):
                self.refuseEdit(refusal)
            case .success(let selection):
                AppLogger.shared.info("Edit", "Выделение прочитано", details: "\(selection.text.count) знаков, \(target.appName)")
                self.recordCommand(for: selection)
            }
        }
    }

    private func recordCommand(for selection: SelectedText) {
        editStage = .recording(selection)
        if isRecording { overlay.setRule(Self.label(for: selection), for: session) } else { startRecording() }
    }

    /// Клавишу отпустили раньше, чем началась запись команды.
    func cancelPendingEdit() {
        guard !isRecording, case .reading = editStage else { return }
        editStage = .none
    }

    private static var editLabel: String { String(localized: "Выделение") }
    private static func label(for selection: SelectedText) -> String {
        selection.isCursor ? String(localized: "Новый текст") : editLabel
    }

    private func refuseEdit(_ refusal: EditRefusal) {
        discardRecording()
        failToStart(.editRefused(refusal))
    }

    /// Останавливает запись, которая не стала ни диктовкой, ни командой.
    private func discardRecording() {
        guard isRecording else { return }
        removeEscMonitor()
        isRecording = false
        if let recording = environment.recorder.stop() { TempFiles.remove(recording.url) }
    }

    private func abandonEdit() {
        if case .processing(let task) = editStage {
            task.cancel()
            removeEscMonitor()
            environment.endHighlight()
            overlay.close(for: session)
        }
        editStage = .none
    }

    private func stopEditRecording(_ selection: SelectedText) {
        // Esc остаётся под наблюдением: им прерывают и ожидание модели
        isRecording = false
        let session = session
        environment.pinHighlight(selection.target.pid)
        guard let recording = environment.recorder.stop() else { return finishEdit(.unreadable, for: session) }
        overlay.advance(to: .recognizing, for: session)
        overlay.relocate(for: session)
        editStage = .processing(Task { @MainActor [weak self, environment] in
            let command = await environment.recognizeCommand(recording.url, recording.duration)
            TempFiles.remove(recording.url)
            guard let self, !Task.isCancelled else { return }
            guard let command else { return self.finishEdit(.commandNotRecognized, for: session) }
            self.overlay.advance(to: .editing, for: session)
            do {
                let result = try await selection.isCursor ? environment.compose(command) : environment.edit(selection.text, command)
                guard !Task.isCancelled else { return }
                // Сравнивать в карточке нечего. Правка в истории тоже не нужна
                guard selection.isCursor || result != selection.text else {
                    AppLogger.shared.info("Edit", "Правка ничего не изменила")
                    return self.finishEdit(.unchanged, for: session)
                }
                self.present(EditProposal(selection: selection, command: command, result: result), session: session)
            } catch TextComposer.Refusal.nothingToWrite {
                guard !Task.isCancelled else { return }
                self.finishEdit(.nothingToWrite, for: session)
            } catch {
                guard !Task.isCancelled else { return }
                let reason = (error as? CleanupBackendError)?.logDescription ?? error.localizedDescription
                AppLogger.shared.warn("Edit", "Правка не удалась", details: reason)
                self.finishEdit(selection.isCursor ? .composeFailed : .editFailed, for: session)
            }
        })
    }

    private func finishEdit(_ result: OverlayResult, for session: Int) {
        removeEscMonitor()
        editStage = .none
        finish(result, for: session)
    }

    @MainActor
    private func present(_ proposal: EditProposal, session: Int) {
        removeEscMonitor()
        editStage = .none
        environment.playSuccess()
        environment.endHighlight()
        overlay.close(for: session)
        environment.presentEdit(proposal) { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .replaced(let text):
                self.saveEdit(proposal, text: text)
                let selection = proposal.selection
                self.announceEdit(selection.isCursor ? .insertion(.pasted, appName: selection.target.appName, notice: nil) : .replaced, for: selection)
            case .copied(let text):
                self.environment.copy(text)
                self.saveEdit(proposal, text: text)
                self.announceEdit(.insertion(.copied, appName: nil, notice: nil), for: proposal.selection)
            case .interrupted(let text):
                // Текст на экране не заменён, поэтому заметка диктовки остаётся как была
                self.insertNote(proposal, text: text)
            case .cancelled:
                break
            }
        }
    }

    /// Замена могла закончиться, когда уже идёт новая запись: её окошко и рамка остаются за ней.
    private func announceEdit(_ result: OverlayResult, for selection: SelectedText) {
        guard !isRecording, !isEditing, !overlay.isVisible else { return }
        overlay.announce(result, rule: Self.label(for: selection))
    }

    private func saveEdit(_ proposal: EditProposal, text: String) {
        guard !proposal.selection.isCursor else { return insertNote(proposal, text: text) }
        history.recordEdit(of: proposal.selection.text, result: text, command: proposal.command)
    }

    /// Отдельная заметка. У нового текста исходного нет, остаётся только просьба.
    private func insertNote(_ proposal: EditProposal, text: String) {
        history.insert(TranscriptionItem(
            date: TranscriptionItem.formattedNow(), text: text, duration: "—", isUnread: true,
            sourceText: proposal.selection.isCursor ? nil : proposal.selection.text, command: proposal.command
        ))
    }

    func stopRecording() {
        guard isRecording else { return }
        switch editStage {
        case .recording(let selection):
            return stopEditRecording(selection)
        case .reading:
            // Клавиши отпущены, пока читалось выделение: команды в записи нет
            discardRecording()
            editStage = .none
            environment.endHighlight()
            return overlay.close(for: session)
        case .none, .processing:
            break
        }
        removeEscMonitor()
        isRecording = false
        let session = session
        let focusTarget = environment.captureFocus()
        if let focusTarget { environment.pinHighlight(focusTarget.pid) }
        // Контекст фиксируется сразу: новая запись сразу после этой не должна его подменить
        let frozenContext = contextCapture.freeze()

        guard let recording = environment.recorder.stop() else {
            AppLogger.shared.warn("Recording", "Запись остановлена без файла")
            finish(.unreadable, for: session)
            return
        }
        AppLogger.shared.info(
            "Recording",
            "Запись остановлена",
            details: String(format: "длительность %.1f с, цель вставки: %@", recording.duration, focusTarget?.appName ?? "?")
        )

        overlay.advance(to: .recognizing, for: session)
        overlay.relocate(for: session)

        Task { @MainActor [weak self] in
            guard let self else {
                TempFiles.remove(recording.url)
                return
            }
            let resolved = self.resolveLevel(for: await frozenContext.resolve())
            if let rule = resolved.ruleName {
                AppLogger.shared.info("Rules", "Правило: \(rule)")
            }
            let job = TranscriptionPipeline.Job(
                source: .recording(recording.url, duration: recording.duration),
                focusTarget: focusTarget,
                level: resolved.level
            )
            self.environment.run(job, { [weak self] in
                self?.overlay.advance(to: .cleaning, for: session)
            }) { [weak self] result in
                defer { TempFiles.remove(recording.url) }
                self?.handle(result, job: job, session: session)
            }
        }
    }

    // MARK: - Контекст диктовки

    private func resolveLevel(for context: DictationContext) -> ResolvedLevel {
        CleanupLevelResolver.resolve(context, rules: DictationRuleStore.shared.rules)
    }

    /// Снимает контекст при начале записи. Подпись режима сначала по приложению, потом уточняется по сайту.
    private func beginDictationContext() {
        // Правила задают тон диктовки, команда их не читает
        if case .recording(let selection) = editStage {
            session = overlay.begin(rule: Self.label(for: selection))
            return
        }
        let app = NSWorkspace.shared.frontmostApplication.map { (pid: $0.processIdentifier, bundleId: $0.bundleIdentifier) }
        let session = overlay.begin(rule: resolveLevel(for: DictationContext(bundleId: app?.bundleId, host: nil)).overlayLabel ?? "")
        self.session = session
        let hasSiteRules = DictationRuleStore.shared.rules.contains { rule in
            if case .site = rule.target { return rule.isEnabled }
            return false
        }
        contextCapture.begin(app: app, readsHost: hasSiteRules) { [weak self] host in
            DispatchQueue.main.async {
                guard let self, !self.isEditing else { return }
                let context = DictationContext(bundleId: app?.bundleId, host: host)
                self.overlay.setRule(self.resolveLevel(for: context).overlayLabel ?? "", for: session)
            }
        }
    }

    func cancelRecording() {
        removeEscMonitor()
        if isEditing {
            abandonEdit()
            discardRecording()
            environment.playCancel()
            environment.endHighlight()
            return overlay.finish(.cancelled(keptInHistory: false), for: session)
        }
        guard isRecording else { return }
        // Esc ловится и в чужих окнах: длинную речь не стираем, а кладём в историю без вставки
        let frozenContext = contextCapture.freeze()
        var keptInHistory = false
        if let recording = environment.recorder.stop() {
            AppLogger.shared.info("Recording", "Запись отменена", details: CancelledRecording.logDetails(duration: recording.duration))
            if CancelledRecording.keepsSpeech(duration: recording.duration) {
                keptInHistory = true
                keepInHistory(recording, context: frozenContext)
            } else {
                TempFiles.remove(recording.url)
            }
        }
        environment.playCancel()
        isRecording = false
        environment.endHighlight()
        overlay.finish(.cancelled(keptInHistory: keptInHistory), for: session)
    }

    /// Распознаёт отменённую запись и сохраняет её в историю. Окошко, подсветка и поле ввода
    /// не трогаются: к этому моменту может идти уже новая запись.
    private func keepInHistory(_ recording: AudioRecorder.Recording, context frozenContext: FrozenDictationContext) {
        Task { @MainActor [weak self] in
            guard let self else {
                TempFiles.remove(recording.url)
                return
            }
            let resolved = self.resolveLevel(for: await frozenContext.resolve())
            let job = TranscriptionPipeline.Job(
                source: .recording(recording.url, duration: recording.duration),
                focusTarget: nil,
                level: resolved.level
            )
            self.environment.run(job, {}) { [weak self] result in
                defer { TempFiles.remove(recording.url) }
                switch result {
                case .success(let output):
                    self?.save(output)
                    AppLogger.shared.info("Recording", "Отменённая запись сохранена в историю", details: "id \(output.noteId)")
                case .failure(let failure):
                    AppLogger.shared.warn("Recording", "Отменённая запись не распознана")
                    self?.keepUnrecognized(job, after: failure)
                }
            }
        }
    }

    private func removeEscMonitor() {
        if let monitor = escMonitor {
            NSEvent.removeMonitor(monitor)
            escMonitor = nil
        }
    }

    // MARK: - Результат

    private func handle(_ result: DictationEnvironment.PipelineResult, job: TranscriptionPipeline.Job, session: Int) {
        switch result {
        case .failure(.tooShort):
            // Случайное касание клавиши: предупреждать не о чем
            guard overlay.isCurrent(session) else { return }
            environment.endHighlight()
            overlay.close(for: session)
        case .failure(.audioUnreadable):
            finish(.unreadable, for: session)
        case .failure(let failure):
            if case .nothingRecognized(let seconds) = failure {
                AppLogger.shared.warn("Recognition", "Речь не распознана", details: String(format: "аудио %.1f с", seconds))
            }
            finish(.notRecognized(keptInHistory: keepUnrecognized(job, after: failure)), for: session)
        case .success(let output):
            save(output)
            environment.insert(output.finalText, job.focusTarget) { [weak self] inserted in
                self?.finishInsertion(inserted, output: output, target: job.focusTarget, session: session)
            }
        }
    }

    /// Итог прошлой записи не трогает ни окошко, ни рамку, ни звук новой: звук попал бы в её микрофон.
    private func finish(_ result: OverlayResult, for session: Int) {
        guard overlay.isCurrent(session) else { return }
        if result.kind == .failure { environment.playWarning() } else { environment.playSuccess() }
        environment.endHighlight()
        overlay.finish(result, for: session)
    }

    private func finishInsertion(_ inserted: InsertionResult, output: TranscriptionPipeline.Output, target: FocusSnapshot?, session: Int) {
        // «ИИ не настроен» показывается раз за запуск: непоказанное не должно этот раз потратить
        guard overlay.isCurrent(session) else { return }
        let notice = fallbackNoticeThrottle.message(
            for: output.fallback,
            providerID: AIProviderStore.shared.providerID,
            engine: VoiceIntelligenceSettings.shared.engine
        )
        finish(.insertion(inserted, appName: target?.appName, notice: notice), for: session)
    }

    /// Кладёт в историю запись, из которой не вышло текста: 20.11.2026 полминуты речи дали пустой
    /// ответ, запись удалилась, и ни вернуть сказанное, ни найти причину было нельзя.
    /// Короткая запись скорее случайна и удаляется, порог тот же, что у отмены.
    @discardableResult
    private func keepUnrecognized(_ job: TranscriptionPipeline.Job, after failure: TranscriptionPipeline.Failure) -> Bool {
        switch failure {
        case .noRecognizer, .nothingRecognized: break
        case .audioUnreadable, .tooShort: return false
        }
        guard case .recording(let url, let duration) = job.source, CancelledRecording.keepsSpeech(duration: duration) else { return false }
        let item = TranscriptionItem(date: TranscriptionItem.formattedNow(), text: "", duration: Self.durationText(duration), isUnread: true)
        history.storeAudio(for: item.id, from: url, move: true)
        history.insert(item)
        AppLogger.shared.info("Recording", "Запись без текста сохранена в историю", details: "id \(item.id)")
        return true
    }

    private static func durationText(_ seconds: TimeInterval) -> String {
        seconds >= 60
            ? String(format: String(localized: "%.0f мин"), seconds / 60)
            : String(format: String(localized: "%.0f сек"), seconds.rounded())
    }

    private func save(_ output: TranscriptionPipeline.Output) {
        let item = TranscriptionItem(
            id: output.noteId,
            date: TranscriptionItem.formattedNow(),
            text: output.finalText,
            duration: Self.durationText(output.audioSeconds),
            speedup: output.speedup,
            isUnread: true,
            spokenText: output.rawText,
            fallbackReason: output.fallback?.noteValue
        )
        history.storeAudio(for: item.id, from: output.audioURL, move: output.ownsAudioFile)
        history.insert(item)
        NotificationCenter.default.post(name: NSNotification.Name("AutoSelectNote"), object: item.id)
    }
}

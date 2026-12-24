import Testing
import Foundation
import AVFoundation
import AppKit
@testable import Tranq

private final class FakeRecorder: AudioRecording {
    var starts = true
    /// Пусто — запись остановилась без файла.
    var duration: TimeInterval? = 5

    func start(onMeter: @escaping (Float, TimeInterval) -> Void) -> Bool { starts }

    func stop() -> AudioRecorder.Recording? {
        duration.map { .init(url: TempFiles.makeURL(prefix: "overlay-test", ext: "wav"), duration: $0) }
    }
}

private final class FakePresenter: OverlayPresenting {
    var isShown = false
    func show() { isShown = true }
    func hide() { isShown = false }
    func relocate() {}
}

/// Диктовка без микрофона, модели и окон: ответы конвейера и таймеры дёргает тест.
@MainActor
private final class Rig {
    let recorder = FakeRecorder()
    let presenter = FakePresenter()
    var status = AVAuthorizationStatus.authorized
    var grants = false
    var insertion = InsertionResult.pasted
    var jobs: [(cleaning: () -> Void, finish: (DictationEnvironment.PipelineResult) -> Void)] = []
    var inserted: [String] = []
    var timers: [(delay: TimeInterval, fire: () -> Void)] = []
    var highlightOn = false
    var sounds: [String] = []
    // Правка выделенного
    var refusal: EditRefusal?
    var selection: Result<SelectedText, EditRefusal> = .success(.init(text: "исходный", target: .init(pid: 1, bundleIdentifier: nil, appName: "Заметки")))
    var readDelay: Duration = .zero
    var command: String? = "исправь ошибки"
    var edited: Result<String, CleanupBackendError> = .success("исправленный")
    var editDelay: Duration = .zero
    var composed: Result<String, Error> = .success("новый текст")
    var requests: [String] = []
    var proposals: [(proposal: EditProposal, close: (EditOutcome) -> Void)] = []
    var copied: [String] = []
    private(set) var overlay: DictationOverlay!
    private(set) var capture: AudioCapture!

    init() {
        overlay = DictationOverlay { [unowned self] delay, work in timers.append((delay, work)) }
        overlay.presenter = presenter
        var environment = DictationEnvironment()
        environment.recorder = recorder
        environment.microphoneStatus = { [unowned self] in status }
        environment.requestMicrophone = { [unowned self] completion in completion(grants) }
        environment.prewarm = {}
        environment.captureFocus = { FocusSnapshot(pid: 1, bundleIdentifier: "test.app", appName: "Заметки") }
        environment.run = { [unowned self] _, cleaning, completion in jobs.append((cleaning, completion)) }
        environment.insert = { [unowned self] text, _, completion in
            inserted.append(text)
            completion(insertion)
        }
        environment.beginHighlight = { [unowned self] in highlightOn = true }
        environment.pinHighlight = { _ in }
        environment.endHighlight = { [unowned self] in highlightOn = false }
        environment.playStart = { [unowned self] in sounds.append("start") }
        environment.playSuccess = { [unowned self] in sounds.append("success") }
        environment.playCancel = { [unowned self] in sounds.append("cancel") }
        environment.playWarning = { [unowned self] in sounds.append("warning") }
        environment.editRefusal = { [unowned self] in refusal }
        environment.readSelection = { [unowned self] _ in
            let answer = selection
            try? await Task.sleep(for: readDelay)
            return answer
        }
        environment.recognizeCommand = { [unowned self] _, _ in command }
        environment.edit = { [unowned self] _, _ in
            let answer = edited
            try await Task.sleep(for: editDelay)
            return try answer.get()
        }
        environment.compose = { [unowned self] request in
            requests.append(request)
            let answer = composed
            try await Task.sleep(for: editDelay)
            return try answer.get()
        }
        environment.presentEdit = { [unowned self] in proposals.append(($0, $1)) }
        environment.dismissEdit = {}
        environment.copy = { [unowned self] in copied.append($0) }
        capture = AudioCapture(environment: environment, overlay: overlay)
    }

    func wait(_ condition: () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        try #require(condition())
    }

    /// Записывает и ждёт, пока задание дойдёт до конвейера.
    func dictate() async throws {
        let before = jobs.count
        capture.startRecording()
        capture.stopRecording()
        for _ in 0..<200 where jobs.count == before { try await Task.sleep(for: .milliseconds(10)) }
        try #require(jobs.count == before + 1)
    }

    var result: OverlayResult? {
        if case .result(let result) = overlay.content.phase { return result }
        return nil
    }
}

private func output(_ text: String, fallback: FallbackReason? = nil) -> TranscriptionPipeline.Output {
    .init(noteId: UUID(), rawText: text, stageOneText: text, finalText: text, isTransformedByAI: fallback == nil,
          fallback: fallback, words: [], audioSeconds: 5, speedup: 1,
          audioURL: TempFiles.makeURL(prefix: "overlay-test", ext: "wav"), ownsAudioFile: false)
}

@Suite(.serialized) @MainActor
struct DictationOverlayTests {
    @Test func normalDictationGoesThroughAllPhases() async throws {
        let rig = Rig()
        rig.capture.startRecording()
        #expect(rig.overlay.content.phase == .recording)
        #expect(rig.highlightOn)
        rig.capture.stopRecording()
        #expect(rig.overlay.content.phase == .recognizing)
        for _ in 0..<200 where rig.jobs.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try #require(rig.jobs.count == 1)
        rig.jobs[0].cleaning()
        #expect(rig.overlay.content.phase == .cleaning)
        rig.jobs[0].finish(.success(output("текст")))
        #expect(rig.result?.kind == .success)
        #expect(rig.result?.appName == "Заметки")
        #expect(!rig.highlightOn)
        #expect(rig.timers.map(\.delay) == [1.0])
        rig.timers[0].fire()
        #expect(!rig.presenter.isShown)
    }

    /// Раньше галочка прошлой записи появлялась посреди новой, а через секунду окошко и рамка пропадали.
    @Test func previousResultLeavesNewRecordingAlone() async throws {
        let rig = Rig()
        try await rig.dictate()
        rig.capture.startRecording()
        rig.jobs[0].cleaning()
        rig.jobs[0].finish(.success(output("первая фраза прошлой записи")))

        #expect(rig.overlay.content.phase == .recording)
        #expect(rig.presenter.isShown)
        #expect(rig.highlightOn)
        #expect(rig.timers.isEmpty)
        #expect(rig.sounds == ["start", "start"])
        #expect(rig.inserted == ["первая фраза прошлой записи"])
        #expect(HistoryStore.shared.items.contains { $0.text == "первая фраза прошлой записи" })
    }

    @Test func previousFailureLeavesNewRecordingAlone() async throws {
        let rig = Rig()
        try await rig.dictate()
        rig.capture.startRecording()
        rig.jobs[0].finish(.failure(.nothingRecognized(audioSeconds: 5)))
        #expect(rig.overlay.content.phase == .recording)
        #expect(rig.highlightOn)
    }

    /// Таймер скрытия прошлого результата не закрывает окошко новой записи.
    @Test func oldHideTimerDoesNotCloseNewRecording() async throws {
        let rig = Rig()
        try await rig.dictate()
        rig.jobs[0].finish(.success(output("текст")))
        rig.capture.startRecording()
        rig.timers[0].fire()
        #expect(rig.presenter.isShown)
        #expect(rig.overlay.content.phase == .recording)
    }

    @Test(arguments: [AVAuthorizationStatus.denied, .restricted, .notDetermined])
    func deniedMicrophoneIsExplained(status: AVAuthorizationStatus) {
        let rig = Rig()
        rig.status = status
        rig.capture.startRecording()
        #expect(!rig.capture.isRecording)
        #expect(rig.result == .microphoneDenied)
        #expect(rig.presenter.isShown)
        #expect(rig.timers.map(\.delay) == [3.5])
    }

    @Test func failedStartIsExplained() {
        let rig = Rig()
        rig.recorder.starts = false
        rig.capture.startRecording()
        #expect(!rig.capture.isRecording)
        #expect(rig.result == .recordingFailed)
    }

    /// Окошко занято ошибкой новой записи: рамка прошлой не должна остаться навсегда.
    @Test func failedStartDuringProcessingRemovesHighlight() async throws {
        let rig = Rig()
        try await rig.dictate()
        rig.recorder.starts = false
        rig.capture.startRecording()
        #expect(!rig.highlightOn)
    }

    /// 20.11.2026: запись на 30 секунд дала пустой текст и удалилась. Теперь звук остаётся в истории.
    @Test(arguments: [TranscriptionPipeline.Failure.nothingRecognized(audioSeconds: 30), .noRecognizer])
    func longUnrecognizedRecordingIsKept(failure: TranscriptionPipeline.Failure) async throws {
        let rig = Rig()
        let known = Set(HistoryStore.shared.items.map(\.id))
        rig.recorder.duration = 30
        try await rig.dictate()
        rig.jobs[0].finish(.failure(failure))

        #expect(rig.result == .notRecognized(keptInHistory: true))
        #expect(rig.result?.detail == String(localized: "Запись в истории"))
        let added = HistoryStore.shared.items.filter { !known.contains($0.id) }
        try #require(added.count == 1)
        #expect(added[0].isUnrecognized)
        #expect(added[0].isUnread == true)
        #expect(HistoryStore.shared.hasAudio(for: added[0].id))
        #expect(rig.inserted.isEmpty)
    }

    @Test(arguments: [(2.9, TranscriptionPipeline.Failure.nothingRecognized(audioSeconds: 2.9)), (30, .audioUnreadable), (30, .tooShort)])
    func nothingToKeepLeavesNoNote(duration: TimeInterval, failure: TranscriptionPipeline.Failure) async throws {
        let rig = Rig()
        let count = HistoryStore.shared.items.count
        rig.recorder.duration = duration
        try await rig.dictate()
        rig.jobs[0].finish(.failure(failure))
        #expect(HistoryStore.shared.items.count == count)
        #expect(rig.result != .notRecognized(keptInHistory: true))
    }

    /// Окошко обещало «Речь в истории», а при пустом ответе запись всё равно удалялась.
    @Test func cancelledUnrecognizedRecordingIsKept() async throws {
        let rig = Rig()
        let known = Set(HistoryStore.shared.items.map(\.id))
        rig.capture.startRecording()
        rig.capture.cancelRecording()
        for _ in 0..<200 where rig.jobs.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        try #require(rig.jobs.count == 1)
        rig.jobs[0].finish(.failure(.nothingRecognized(audioSeconds: 5)))
        let added = HistoryStore.shared.items.filter { !known.contains($0.id) }
        try #require(added.count == 1)
        #expect(HistoryStore.shared.hasAudio(for: added[0].id))
    }

    @Test func recordingWithoutFileDoesNotHang() {
        let rig = Rig()
        rig.recorder.duration = nil
        rig.capture.startRecording()
        rig.capture.stopRecording()
        #expect(rig.result == .unreadable)
        #expect(!rig.highlightOn)
        #expect(rig.timers.count == 1)
    }

    @Test func accidentalTouchClosesSilently() async throws {
        let rig = Rig()
        try await rig.dictate()
        rig.jobs[0].finish(.failure(.tooShort))
        #expect(!rig.presenter.isShown)
        #expect(!rig.highlightOn)
        #expect(!rig.sounds.contains("warning"))
    }

    @Test(arguments: [(1.0, false, 1.0), (5.0, true, 2.5)])
    func cancelSaysWhetherSpeechIsKept(duration: TimeInterval, kept: Bool, delay: TimeInterval) {
        let rig = Rig()
        rig.recorder.duration = duration
        rig.capture.startRecording()
        rig.capture.cancelRecording()
        #expect(rig.result == .cancelled(keptInHistory: kept))
        #expect(rig.result?.detail == (kept ? String(localized: "Речь в истории") : nil))
        #expect(rig.timers.map(\.delay) == [delay])
        #expect(!rig.highlightOn)
    }

    /// Раньше вместо причины было видно только «Скопировано».
    @Test func modelFailureIsShownWhenTextIsOnlyCopied() async throws {
        let rig = Rig()
        rig.insertion = .copied
        try await rig.dictate()
        rig.jobs[0].finish(.success(output("текст", fallback: .timeout)))
        #expect(rig.result?.title == String(localized: "ИИ не ответил"))
        #expect(rig.result?.detail == String(localized: "Текст в буфере"))
    }

    @Test func fallbackReasonIsSavedInNote() async throws {
        let rig = Rig()
        try await rig.dictate()
        rig.jobs[0].finish(.success(output("заметка с причиной отката", fallback: .providerError(503))))
        let note = HistoryStore.shared.items.first { $0.text == "заметка с причиной отката" }
        #expect(note?.fallbackReason == "providerError: 503")
    }

    /// Окошко прошлой записи скрыто новой: «ИИ не настроен» не показан и должен дождаться следующего раза.
    @Test func unseenNoticeIsNotSpent() async throws {
        let rig = Rig()
        try await rig.dictate()
        try await rig.dictate()
        rig.jobs[0].finish(.success(output("раз", fallback: .notConfigured)))
        rig.jobs[1].finish(.success(output("два", fallback: .notConfigured)))
        #expect(rig.result?.title == String(localized: "ИИ не настроен"))
    }
}

/// Настоящая панель: место меняется посреди появления.
@Suite(.serialized) @MainActor
struct OverlayPanelManagerTests {
    @Test(.enabled(if: !NSScreen.screens.isEmpty)) func relocationDuringAppearanceWins() async throws {
        let preferences = AppPreferences.shared
        let before = preferences.overlayPosition
        defer { preferences.overlayPosition = before }
        preferences.overlayPosition = .top
        let manager = OverlayPanelManager.shared
        manager.show()
        defer { manager.hide() }
        try await Task.sleep(for: .milliseconds(60))
        preferences.overlayPosition = .bottom
        let panel = try #require(NSApp.windows.first { $0.frame.size == OverlayMetrics.panelSize && $0.isVisible })
        // На загруженной машине анимация идёт дольше своих 0,22 с: ждём конца появления, а не время
        for _ in 0..<200 where panel.alphaValue < 1 { try await Task.sleep(for: .milliseconds(50)) }
        // Запас, чтобы идущее появление успело бы вернуть окошко, если бы сдвиг его не отменил
        try await Task.sleep(for: .milliseconds(300))
        let screen = try #require(NSScreen.screens.first { $0.frame.contains(CGPoint(x: panel.frame.midX, y: panel.frame.midY)) })
        #expect(panel.frame.midY < screen.frame.midY)
        #expect(panel.alphaValue == 1)
    }
}

struct OverlayResultTests {
    @Test func everyInsertionOutcomeKeepsTheReason() {
        let outcomes: [InsertionResult] = [.pasted, .copied, .focusChanged(targetAppName: "A", currentAppName: "B"),
                                           .secureInput(appName: "A"), .accessibilityDenied]
        for outcome in outcomes {
            let result = OverlayResult.insertion(outcome, appName: "A", notice: "причина")
            #expect([result.title, result.detail].contains("причина"))
            #expect(result.kind == .warning)
        }
    }

    @Test func plainOutcomes() {
        #expect(OverlayResult.insertion(.pasted, appName: "A", notice: nil).appName == "A")
        #expect(OverlayResult.insertion(.copied, appName: "A", notice: nil).kind == .clipboard)
        #expect(OverlayResult.insertion(.secureInput(appName: "A"), appName: "A", notice: nil).detail == String(localized: "Текст в буфере"))
    }

    /// У каждой строки окошка есть перевод: раньше «Скопировано» и причины сбоя показывались по-русски и в английском.
    @Test func everyStringIsTranslated() throws {
        let english = try #require(Bundle.main.path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:)))
        for key in ["Вставлено", "Вставлено без ИИ", "Текст в буфере", "Скопировано", "Вставьте через ⌘V", "Защищенный ввод",
                    "Нет доступа", "Отменено", "Речь в истории", "Речь не распознана", "Запись не читается",
                    "Микрофон недоступен", "Разрешите в настройках", "Запись не началась", "Обработка", "Обработано", "Overlay.Recognizing",
                    "Выделение", "Правка", "Исходный", "Заменить", "Не заменено", "Заменено", "⌘Z вернёт", "Выделите текст",
                    "Выделение не читается", "Попробуйте ещё раз", "Команда не распознана", "Не удалось исправить",
                    "Исходный текст на месте", "Модель не настроена", "Текст слишком длинный", "Исправить или написать",
                    "Новый текст", "Вставить", "Не вставлено", "Не удалось написать", "Писать нечего", "Ничего не изменилось", "Выделите текст или уточните просьбу",
                    "Шлюз недоступен", "Ошибка шлюза", "ИИ недоступен", "Ошибка ИИ", "ИИ не ответил", "ИИ не настроен",
                    "Монохром", "Лёд", "Синий", "Сирень", "Розовый", "Салатовый", "Цвет рамки", "Окно диктовки", "Сверху", "Снизу"] {
            let value = english.localizedString(forKey: key, value: nil, table: nil)
            #expect(value != key && value.range(of: "[а-яё]", options: [.regularExpression, .caseInsensitive]) == nil, "\(key)")
        }
    }
}

struct OverlayPlacementTests {
    private let size = CGSize(width: 244, height: 48)
    /// MacBook с вырезом, Dock скрыт.
    private let notched = ScreenGeometry(frame: CGRect(x: 0, y: 0, width: 1728, height: 1117),
                                         visibleFrame: CGRect(x: 0, y: 0, width: 1728, height: 1079), notchHeight: 38)
    /// Монитор без выреза слева и выше главного, Dock 70 точек.
    private let flat = ScreenGeometry(frame: CGRect(x: -1920, y: 200, width: 1920, height: 1080),
                                      visibleFrame: CGRect(x: -1920, y: 270, width: 1920, height: 985))

    private func rect(_ position: OverlayPosition, _ screen: ScreenGeometry, _ window: CGRect? = nil) -> CGRect {
        OverlayPlacement.hudRect(size: size, position: position, screen: screen, window: window)
    }

    @Test func topIsBelowMenuBarAndCentered() {
        #expect(rect(.top, notched).maxY == 1071)
        #expect(rect(.top, notched).midX == 864)
        #expect(rect(.top, flat).maxY == 1247)
        #expect(rect(.top, flat).midX == -960)
    }

    @Test func bottomIsAboveDock() {
        #expect(rect(.bottom, flat).minY == 282)
        #expect(rect(.bottom, notched).minY == 12)
    }

    @Test func fullScreenIgnoresMenuBarAndDock() {
        #expect(rect(.top, flat, flat.frame).maxY == 1272)
        #expect(rect(.bottom, flat, flat.frame).minY == 212)
    }

    @Test func fullScreenStaysBelowNotch() {
        #expect(rect(.top, notched, notched.frame).maxY == 1071)
        let hiddenMenuBar = ScreenGeometry(frame: notched.frame, visibleFrame: notched.frame, notchHeight: 38)
        #expect(rect(.top, hiddenMenuBar).maxY == 1071)
    }

    @Test func ordinaryWindowDoesNotCountAsFullScreen() {
        #expect(rect(.bottom, flat, flat.visibleFrame).minY == 282)
        #expect(rect(.top, flat, CGRect(x: -1900, y: 300, width: 800, height: 600)).maxY == 1247)
    }

    @Test func screenWithMostOfTheWindowWins() {
        let frames = [notched.frame, flat.frame]
        #expect(OverlayPlacement.screenIndex(for: CGRect(x: -900, y: 300, width: 1000, height: 500), among: frames) == 1)
        #expect(OverlayPlacement.screenIndex(for: CGRect(x: 100, y: 300, width: 500, height: 500), among: frames) == 0)
    }

    /// Монитор отключили: экрана для окна нет, дальше берётся активный.
    @Test func lostScreenGivesNothing() {
        #expect(OverlayPlacement.screenIndex(for: CGRect(x: -900, y: 300, width: 500, height: 500), among: [notched.frame]) == nil)
        #expect(OverlayPlacement.screenIndex(for: nil, among: [notched.frame]) == nil)
    }
}

struct OverlayPreferenceTests {
    private let defaults = UserDefaults(suiteName: "tranq-overlay-\(UUID().uuidString)")!

    @Test func defaultsAreTopAndIce() {
        #expect(AppPreferences.overlayPosition(in: defaults) == .top)
        #expect(AppPreferences.highlightColor(in: defaults) == .ice)
    }

    @Test func storedValuesWinAndUnknownFallBack() {
        defaults.set("bottom", forKey: "overlayPosition")
        defaults.set("pink", forKey: "windowHighlightColor")
        #expect(AppPreferences.overlayPosition(in: defaults) == .bottom)
        #expect(AppPreferences.highlightColor(in: defaults) == .pink)
        defaults.set("nowhere", forKey: "overlayPosition")
        defaults.set("gold", forKey: "windowHighlightColor")
        #expect(AppPreferences.overlayPosition(in: defaults) == .top)
        #expect(AppPreferences.highlightColor(in: defaults) == .ice)
    }
}

struct FallbackReasonNoteTests {
    @Test func oldNoteReadsWithoutReason() throws {
        let old = #"{"id":"6F1C1B52-0C62-4B52-9F0E-0C8C3A0F7D11","date":"19.11.2026, 10:00","text":"т","duration":"5 сек"}"#
        let note = try JSONDecoder().decode(TranscriptionItem.self, from: Data(old.utf8))
        #expect(note.fallbackReason == nil)
    }

    @Test func reasonSurvivesEditingAndCoding() throws {
        let note = TranscriptionItem(date: "19.11.2026, 10:00", text: "т", duration: "5 сек", fallbackReason: "timeout")
        #expect(note.withText("другой").fallbackReason == "timeout")
        #expect(try JSONDecoder().decode(TranscriptionItem.self, from: JSONEncoder().encode(note)) == note)
    }
}

/// Правка выделенного: запись команды, окошко и отказы. Диктовка при этом не запускается.
extension DictationOverlayTests {
    private func startEdit(_ rig: Rig) async throws {
        rig.capture.startEditing()
        try await rig.wait { rig.capture.isRecording }
    }

    @Test func editGoesFromSelectionToHistory() async throws {
        let rig = Rig()
        try await startEdit(rig)
        #expect(rig.overlay.content == OverlayContent(phase: .recording, rule: String(localized: "Выделение")))
        rig.capture.stopRecording()
        try await rig.wait { !rig.proposals.isEmpty }
        #expect(rig.jobs.isEmpty)
        #expect(rig.inserted.isEmpty)
        #expect(!rig.presenter.isShown)
        #expect(!rig.highlightOn)
        let (proposal, close) = rig.proposals[0]
        #expect(proposal.command == "исправь ошибки")
        let text = "правка \(UUID().uuidString)"
        close(.replaced(text))
        #expect(rig.result == .replaced)
        let note = try #require(HistoryStore.shared.items.first { $0.text == text })
        #expect(note.sourceText == "исходный")
        #expect(note.command == "исправь ошибки")
    }

    /// Замена закончилась, когда уже идёт новая диктовка: окошко и рамка остаются за диктовкой.
    @Test func lateReplaceLeavesNewDictationAlone() async throws {
        let rig = Rig()
        try await startEdit(rig)
        rig.capture.stopRecording()
        try await rig.wait { !rig.proposals.isEmpty }
        rig.capture.startRecording()
        rig.proposals[0].close(.replaced("правка \(UUID().uuidString)"))
        #expect(rig.overlay.content.phase == .recording)
        rig.capture.stopRecording()
        try await rig.wait { rig.jobs.count == 1 }
        rig.jobs[0].finish(.failure(.tooShort))
        #expect(!rig.highlightOn)
        #expect(!rig.presenter.isShown)
    }

    @Test(arguments: [EditRefusal.secureInput, .tooLong, .unreadable]) func refusedSelectionDoesNotRecord(_ refusal: EditRefusal) async throws {
        let rig = Rig()
        rig.selection = .failure(refusal)
        rig.capture.startEditing()
        try await rig.wait { rig.result != nil }
        #expect(rig.result == .editRefused(refusal))
        #expect(!rig.capture.isRecording)
        #expect(rig.sounds == ["warning"])
        // После отказа обычная диктовка работает
        try await rig.dictate()
    }

    @Test(arguments: [EditRefusal.noAccess, .notConfigured]) func refusedBeforeReading(_ refusal: EditRefusal) {
        let rig = Rig()
        rig.refusal = refusal
        rig.capture.startEditing()
        #expect(rig.result == .editRefused(refusal))
    }

    /// Модификатор нажат вторым: идущая запись становится командой, а не вставляется.
    @Test func startedDictationBecomesEdit() async throws {
        let rig = Rig()
        rig.capture.startRecording()
        rig.capture.startEditing()
        #expect(rig.overlay.content.rule == String(localized: "Выделение"))
        try await Task.sleep(for: .milliseconds(50))
        rig.capture.stopRecording()
        try await rig.wait { !rig.proposals.isEmpty }
        #expect(rig.jobs.isEmpty)
        #expect(rig.sounds.filter { $0 == "start" }.count == 1)
    }

    /// Модификатор нажат вторым, а выделения нет: идущая запись становится просьбой.
    @Test func startedDictationWithoutSelectionBecomesRequest() async throws {
        let rig = Rig()
        rig.selection = .failure(.nothingSelected)
        rig.capture.startRecording()
        rig.capture.startEditing()
        try await rig.wait { rig.overlay.content.rule == String(localized: "Новый текст") }
        rig.capture.stopRecording()
        try await rig.wait { !rig.proposals.isEmpty }
        #expect(rig.jobs.isEmpty)
        #expect(rig.sounds.filter { $0 == "start" }.count == 1)
    }

    @Test func requestWithoutSelectionGoesToHistory() async throws {
        let rig = Rig()
        rig.selection = .failure(.nothingSelected)
        rig.command = "напиши поздравление"
        try await startEdit(rig)
        #expect(rig.overlay.content == OverlayContent(phase: .recording, rule: String(localized: "Новый текст")))
        rig.capture.stopRecording()
        try await rig.wait { !rig.proposals.isEmpty }
        #expect(rig.requests == ["напиши поздравление"])
        #expect(rig.inserted.isEmpty)
        let (proposal, close) = rig.proposals[0]
        #expect(proposal.selection.isCursor)
        #expect(proposal.result == "новый текст")
        let text = "поздравление \(UUID().uuidString)"
        close(.replaced(text))
        #expect(rig.result == .insertion(.pasted, appName: "Заметки", notice: nil))
        let note = try #require(HistoryStore.shared.items.first { $0.text == text })
        #expect(note.command == "напиши поздравление")
        // Без исходного и сказанного: в заметке один текст, а `list_dictations` её пропускает
        #expect(note.sourceText == nil)
        #expect(note.spokenText == nil)
        #expect(NoteText.available(for: note) == [.result])
    }

    @Test func newTextIsNotInsertedWithoutConfirmation() async throws {
        let copied = Rig()
        copied.selection = .failure(.nothingSelected)
        try await startEdit(copied)
        copied.capture.stopRecording()
        try await copied.wait { !copied.proposals.isEmpty }
        let text = "копия \(UUID().uuidString)"
        copied.proposals[0].close(.copied(text))
        #expect(copied.copied == [text])
        #expect(copied.result?.kind == .clipboard)

        let cancelled = Rig()
        cancelled.selection = .failure(.nothingSelected)
        try await startEdit(cancelled)
        cancelled.capture.stopRecording()
        try await cancelled.wait { !cancelled.proposals.isEmpty }
        let count = HistoryStore.shared.items.count
        cancelled.proposals[0].close(.cancelled)
        #expect(HistoryStore.shared.items.count == count)
        #expect(cancelled.copied.isEmpty && cancelled.inserted.isEmpty)
    }

    @Test func failedRequestSaysWhy() async throws {
        let answers: [(Error, OverlayResult)] = [
            (CleanupBackendError.truncated, .composeFailed), (TextComposer.Refusal.nothingToWrite, .nothingToWrite)
        ]
        for (error, expected) in answers {
            let rig = Rig()
            rig.selection = .failure(.nothingSelected)
            rig.composed = .failure(error)
            try await startEdit(rig)
            rig.capture.stopRecording()
            try await rig.wait { rig.result != nil }
            #expect(rig.result == expected)
            #expect(rig.proposals.isEmpty)
        }
    }

    @Test func unchangedEditSaysSoWithoutCard() async throws {
        let rig = Rig()
        let source = try rig.selection.get().text
        rig.edited = .success(source)
        let count = HistoryStore.shared.items.count
        try await startEdit(rig)
        rig.capture.stopRecording()
        try await rig.wait { rig.result != nil }
        #expect(rig.result == .unchanged)
        #expect(rig.proposals.isEmpty)
        #expect(HistoryStore.shared.items.count == count)
    }

    @Test func escapeCancelsRequestAndWaiting() async throws {
        let recording = Rig()
        recording.selection = .failure(.nothingSelected)
        try await startEdit(recording)
        recording.capture.cancelRecording()
        #expect(recording.result == .cancelled(keptInHistory: false))
        #expect(recording.requests.isEmpty)

        let waiting = Rig()
        waiting.selection = .failure(.nothingSelected)
        waiting.editDelay = .milliseconds(80)
        try await startEdit(waiting)
        waiting.capture.stopRecording()
        try await waiting.wait { waiting.overlay.content.phase == .editing }
        waiting.capture.cancelRecording()
        try await Task.sleep(for: .milliseconds(200))
        #expect(waiting.result == .cancelled(keptInHistory: false))
        #expect(waiting.proposals.isEmpty)
    }

    @Test func releaseWhileReadingStartsNothing() async throws {
        let rig = Rig()
        rig.readDelay = .milliseconds(50)
        rig.capture.startEditing()
        rig.capture.cancelPendingEdit()
        try await Task.sleep(for: .milliseconds(150))
        #expect(!rig.capture.isRecording)
        #expect(rig.sounds.isEmpty)
    }

    @Test func failuresKeepSourceText() async throws {
        let silent = Rig()
        silent.command = nil
        try await startEdit(silent)
        silent.capture.stopRecording()
        try await silent.wait { silent.result != nil }
        #expect(silent.result == .commandNotRecognized)

        let broken = Rig()
        broken.edited = .failure(.truncated)
        try await startEdit(broken)
        broken.capture.stopRecording()
        try await broken.wait { broken.result != nil }
        #expect(broken.result == .editFailed)
        #expect(broken.proposals.isEmpty)
        #expect(broken.inserted.isEmpty)
    }

    @Test func escapeCancelsRecordingAndWaiting() async throws {
        let recording = Rig()
        try await startEdit(recording)
        recording.capture.cancelRecording()
        #expect(recording.result == .cancelled(keptInHistory: false))
        #expect(recording.jobs.isEmpty)

        let waiting = Rig()
        waiting.editDelay = .milliseconds(80)
        try await startEdit(waiting)
        waiting.capture.stopRecording()
        try await waiting.wait { waiting.overlay.content.phase == .editing }
        waiting.capture.cancelRecording()
        try await Task.sleep(for: .milliseconds(200))
        #expect(waiting.result == .cancelled(keptInHistory: false))
        #expect(waiting.proposals.isEmpty)
        #expect(!waiting.highlightOn)
    }

    @Test func newDictationReplacesWaitingEdit() async throws {
        let rig = Rig()
        rig.editDelay = .milliseconds(80)
        try await startEdit(rig)
        rig.capture.stopRecording()
        try await rig.wait { rig.overlay.content.phase == .editing }
        rig.capture.startRecording()
        try await Task.sleep(for: .milliseconds(200))
        #expect(rig.overlay.content.phase == .recording)
        #expect(rig.proposals.isEmpty)
        rig.capture.stopRecording()
        try await rig.wait { rig.jobs.count == 1 }
    }
}

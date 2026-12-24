import Foundation

/// Итог диктовки в окошке: вид, строки и время показа.
struct OverlayResult: Equatable {
    enum Kind: Equatable {
        /// Вставлено.
        case success
        /// Текст в буфере, вставить осталось вручную.
        case clipboard
        /// Текст получен, но с оговоркой.
        case warning
        /// Не получилось.
        case failure
        /// Отменено человеком.
        case cancelled
    }

    let kind: Kind
    let title: String
    var detail: String?
    /// Куда вставлено, справа от первой строки.
    var appName: String?
    let duration: TimeInterval

    static let shortDuration: TimeInterval = 1.0
    static let noteDuration: TimeInterval = 2.5
    static let failureDuration: TimeInterval = 3.5
}

extension OverlayResult {
    /// Итог вставки. `notice` — причина, по которой текст не прошёл через модель: она видна при любом исходе.
    static func insertion(_ result: InsertionResult, appName: String?, notice: String?) -> OverlayResult {
        let onClipboard = String(localized: "Текст в буфере")
        switch result {
        case .pasted:
            if let notice {
                return .init(kind: .warning, title: notice, detail: String(localized: "Вставлено без ИИ"), duration: noteDuration)
            }
            return .init(kind: .success, title: String(localized: "Вставлено"), appName: appName, duration: shortDuration)
        case .copied, .focusChanged:
            if let notice {
                return .init(kind: .warning, title: notice, detail: onClipboard, duration: noteDuration)
            }
            return .init(kind: .clipboard, title: String(localized: "Скопировано"),
                         detail: String(localized: "Вставьте через ⌘V"), duration: noteDuration)
        case .secureInput:
            return .init(kind: .warning, title: String(localized: "Защищенный ввод"), detail: notice ?? onClipboard, duration: noteDuration)
        case .accessibilityDenied:
            return .init(kind: .warning, title: String(localized: "Нет доступа"), detail: notice ?? onClipboard, duration: noteDuration)
        }
    }

    static func cancelled(keptInHistory: Bool) -> OverlayResult {
        .init(kind: .cancelled, title: String(localized: "Отменено"),
              detail: keptInHistory ? String(localized: "Речь в истории") : nil,
              duration: keptInHistory ? noteDuration : shortDuration)
    }

    static func notRecognized(keptInHistory: Bool) -> OverlayResult {
        .init(kind: .failure, title: String(localized: "Речь не распознана"),
              detail: keptInHistory ? String(localized: "Запись в истории") : nil, duration: failureDuration)
    }

    static var unreadable: OverlayResult {
        .init(kind: .failure, title: String(localized: "Запись не читается"), duration: failureDuration)
    }

    static var microphoneDenied: OverlayResult {
        .init(kind: .failure, title: String(localized: "Микрофон недоступен"),
              detail: String(localized: "Разрешите в настройках"), duration: failureDuration)
    }

    static var recordingFailed: OverlayResult {
        .init(kind: .failure, title: String(localized: "Запись не началась"), duration: failureDuration)
    }
}

extension OverlayResult {
    /// Правка выделенного не началась.
    static func editRefused(_ refusal: EditRefusal) -> OverlayResult {
        let title: String
        var detail: String?
        switch refusal {
        case .nothingSelected: title = String(localized: "Выделите текст")
        case .secureInput: title = String(localized: "Защищенный ввод")
        case .noAccess: (title, detail) = (String(localized: "Нет доступа"), String(localized: "Разрешите в настройках"))
        case .tooLong: title = String(localized: "Текст слишком длинный")
        case .notConfigured: title = String(localized: "Модель не настроена")
        case .unreadable: (title, detail) = (String(localized: "Выделение не читается"), String(localized: "Попробуйте ещё раз"))
        }
        return .init(kind: .failure, title: title, detail: detail, duration: noteDuration)
    }

    static var commandNotRecognized: OverlayResult {
        .init(kind: .failure, title: String(localized: "Команда не распознана"), duration: noteDuration)
    }

    static var editFailed: OverlayResult {
        .init(kind: .failure, title: String(localized: "Не удалось исправить"),
              detail: String(localized: "Исходный текст на месте"), duration: noteDuration)
    }

    /// Модель вернула выделенное как было.
    static var unchanged: OverlayResult {
        .init(kind: .warning, title: String(localized: "Ничего не изменилось"), duration: noteDuration)
    }

    static var composeFailed: OverlayResult {
        .init(kind: .failure, title: String(localized: "Не удалось написать"),
              detail: String(localized: "Попробуйте ещё раз"), duration: noteDuration)
    }

    /// Просьба не про новый текст: чаще всего забыли выделить то, что надо исправить.
    static var nothingToWrite: OverlayResult {
        .init(kind: .failure, title: String(localized: "Писать нечего"),
              detail: String(localized: "Выделите текст или уточните просьбу"), duration: failureDuration)
    }

    static var replaced: OverlayResult {
        .init(kind: .success, title: String(localized: "Заменено"), detail: String(localized: "⌘Z вернёт"), duration: noteDuration)
    }
}

enum OverlayPhase: Equatable {
    case recording
    case recognizing
    case cleaning
    /// Модель выполняет команду над выделенным.
    case editing
    case result(OverlayResult)
}

/// Всё, что рисует окошко: этап и подпись правила слева на рамке.
struct OverlayContent: Equatable {
    var phase: OverlayPhase
    /// Пусто при обычной очистке.
    var rule: String = ""
}

/// Показ панели на экране. Отделён, чтобы состояние проверялось без окон.
protocol OverlayPresenting: AnyObject {
    func show()
    func hide()
    /// Окно вставки могло оказаться на другом экране.
    func relocate()
}

/// Состояние окошка диктовки. Каждая запись получает свой номер, и менять окошко
/// может только последняя: результат прошлой записи чужое окошко не трогает.
/// Только с главного потока.
final class DictationOverlay: ObservableObject {
    typealias Scheduler = (TimeInterval, @escaping () -> Void) -> Void

    static let shared: DictationOverlay = {
        let overlay = DictationOverlay()
        overlay.presenter = OverlayPanelManager.shared
        return overlay
    }()

    /// Остаётся прежним, пока окошко гаснет, иначе оно опустело бы раньше, чем исчезло.
    @Published private(set) var content = OverlayContent(phase: .recording)
    private(set) var isVisible = false
    private(set) var session = 0

    weak var presenter: OverlayPresenting?
    private let schedule: Scheduler

    init(schedule: @escaping Scheduler = { delay, work in
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }) {
        self.schedule = schedule
    }

    /// Номер новой записи. Прошлая с этого момента окошком не управляет.
    func begin(rule: String = "") -> Int {
        session += 1
        display(OverlayContent(phase: .recording, rule: rule))
        return session
    }

    /// Запись не состоялась: сразу показывает причину, без кадра с волной.
    func fail(_ result: OverlayResult) {
        session += 1
        display(OverlayContent(phase: .result(result)))
        hideLater(after: result.duration, session: session)
    }

    func isCurrent(_ session: Int) -> Bool { session == self.session }

    func setRule(_ rule: String, for session: Int) {
        guard isCurrent(session), isVisible, content.rule != rule else { return }
        content.rule = rule
    }

    /// Показывает итог, когда окошко уже закрыто: правка закончилась в своём окне.
    func announce(_ result: OverlayResult, rule: String) {
        session += 1
        display(OverlayContent(phase: .result(result), rule: rule))
        hideLater(after: result.duration, session: session)
    }

    func advance(to phase: OverlayPhase, for session: Int) {
        guard isCurrent(session), isVisible else { return }
        content.phase = phase
    }

    func relocate(for session: Int) {
        guard isCurrent(session), isVisible else { return }
        presenter?.relocate()
    }

    func finish(_ result: OverlayResult, for session: Int) {
        guard isCurrent(session) else { return }
        display(OverlayContent(phase: .result(result), rule: content.rule))
        hideLater(after: result.duration, session: session)
    }

    func close(for session: Int) {
        guard isCurrent(session), isVisible else { return }
        isVisible = false
        presenter?.hide()
    }

    private func display(_ content: OverlayContent) {
        self.content = content
        isVisible = true
        presenter?.show()
    }

    private func hideLater(after delay: TimeInterval, session: Int) {
        schedule(delay) { [weak self] in self?.close(for: session) }
    }
}

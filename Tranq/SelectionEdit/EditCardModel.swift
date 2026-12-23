import Foundation

/// Готовая правка: что было, что стало и по какой команде. Без выделения — новый текст и просьба.
struct EditProposal: Equatable {
    let selection: SelectedText
    let command: String
    let result: String
}

/// Чем закончилось окно с результатом.
enum EditOutcome: Equatable {
    case replaced(String)
    case copied(String)
    /// Закрыто человеком: исходный текст остаётся.
    case cancelled
    /// Закрыто новой записью: человек от результата не отказывался, поэтому он сохраняется в истории.
    case interrupted(String)
}

/// Состояние окна с результатом. Без окон, чтобы проверялось тестами. Только с главного потока.
@MainActor
final class EditCardModel: ObservableObject {
    let proposal: EditProposal
    @Published var text: String { didSet { if text != oldValue, text != proposal.result { marks = [] } } }
    /// Убранное из исходного текста.
    let removedMarks: [NSRange]
    @Published private(set) var marks: [NSRange]
    @Published var showsOriginal = false
    /// Вставить не удалось: вместо замены предлагается копирование.
    @Published private(set) var isNotReplaced: Bool
    private(set) var isReplacing = false
    private var isClosed = false
    /// Новая запись началась во время замены: после неудачи окно поверх неё не возвращается.
    private var isInterrupted = false

    private let replace: (String) async -> Bool
    private let onClose: (EditOutcome) -> Void
    /// Окно уступает клавиатуру чужому приложению на время замены.
    var setVisible: (Bool) -> Void = { _ in }

    init(proposal: EditProposal, isNotReplaced: Bool = false,
         replace: @escaping (String) async -> Bool, onClose: @escaping (EditOutcome) -> Void) {
        self.isNotReplaced = isNotReplaced
        self.proposal = proposal
        self.replace = replace
        self.onClose = onClose
        text = proposal.result
        let changes = proposal.selection.isCursor ? .init() : EditDiff.changes(from: proposal.selection.text, to: proposal.result)
        removedMarks = changes.removed
        marks = changes.added
    }

    /// `Return` и главная кнопка: заменить, а после неудачи скопировать.
    func confirm() {
        guard !isReplacing, !isClosed else { return }
        guard !isNotReplaced else { return close(.copied(text)) }
        isReplacing = true
        let new = text
        setVisible(false)
        Task {
            let replaced = await replace(new)
            isReplacing = false
            guard !isClosed else { return }
            if replaced {
                close(.replaced(new))
            } else if isInterrupted {
                close(.interrupted(new))
            } else {
                isNotReplaced = true
                setVisible(true)
            }
        }
    }

    func cancel() {
        guard !isReplacing else { return }
        close(.cancelled)
    }

    func interrupt() {
        // Во время замены исход решает она: повторная запись в историю не нужна
        guard !isReplacing else { return isInterrupted = true }
        close(.interrupted(text))
    }

    private func close(_ outcome: EditOutcome) {
        guard !isClosed else { return }
        isClosed = true
        setVisible(false)
        onClose(outcome)
    }
}

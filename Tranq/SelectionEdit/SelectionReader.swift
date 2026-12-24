import Foundation
import AppKit
import ApplicationServices

/// Выделенный текст и всё, что нужно, чтобы вернуть на его место новый.
/// Пустой `text` значит, что выделения нет: новый текст встанет в курсор.
struct SelectedText: Equatable {
    let text: String
    let target: FocusSnapshot
    /// Место в поле. Пусто, если текст прочитан через ⌘C.
    var range: NSRange?
    /// Где выделение на экране, в координатах AppKit.
    var bounds: CGRect?

    var isCursor: Bool { text.isEmpty }
    static func cursor(in target: FocusSnapshot) -> SelectedText { .init(text: "", target: target) }
}

/// Почему правка не началась. Запись в этих случаях не идёт.
enum EditRefusal: Error, Equatable {
    case nothingSelected
    case secureInput
    case noAccess
    case tooLong
    case notConfigured
    /// Приложение не ответило, а ⌘C в нём без выделения скопировал бы строку.
    case unreadable
}

/// Содержимое буфера целиком, со всеми типами: после чтения и замены он возвращается как был.
struct PasteboardSnapshot {
    private let items: [[NSPasteboard.PasteboardType: Data]]

    init(_ pasteboard: NSPasteboard) {
        items = (pasteboard.pasteboardItems ?? []).map { item in
            item.types.reduce(into: [:]) { result, type in result[type] = item.data(forType: type) }
        }
    }

    func restore(to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.writeObjects(items.map { types in
            let item = NSPasteboardItem()
            types.forEach { item.setData($1, forType: $0) }
            return item
        })
    }
}

/// Очередь действий с буфером: два чтения или чтение во время замены приняли бы чужой текст за прежний буфер.
@MainActor
private enum PasteboardQueue {
    private static var last: [NSPasteboard.Name: Task<Void, Never>] = [:]

    @discardableResult
    static func add<T>(_ pasteboard: NSPasteboard, _ work: @escaping @MainActor () async -> T) -> Task<T, Never> {
        let previous = last[pasteboard.name]
        let task = Task { @MainActor in
            await previous?.value
            return await work()
        }
        last[pasteboard.name] = Task { _ = await task.value }
        return task
    }
}

/// Ожидание опоздавшего ⌘C. Прекращается, как только Tranq сам пишет в тот же буфер.
enum LateCopyWatch {
    private static let lock = NSLock()
    private static var tasks: [NSPasteboard.Name: Task<Void, Never>] = [:]

    static func start(_ pasteboard: NSPasteboard, _ task: Task<Void, Never>) {
        lock.withLock { tasks.updateValue(task, forKey: pasteboard.name) }?.cancel()
    }

    static func cancel(_ pasteboard: NSPasteboard) {
        lock.withLock { tasks.removeValue(forKey: pasteboard.name) }?.cancel()
    }
}

/// Ответ Accessibility о выделении.
enum AccessibilitySelection: Equatable {
    case text(String, range: NSRange?, bounds: CGRect?, isEditable: Bool)
    /// Поле ответило, что выделения нет.
    case empty
    case secure
    /// Ответа нет. `wakesUp` — приложение на Chromium: дерево оно строит только после просьбы.
    case silent(wakesUp: Bool)
}

/// Чтение и замена выделенного в чужом приложении. Внешние действия подменяются в тестах.
@MainActor
struct SelectionService {
    static let maxCharacters = 2500

    var pasteboard: NSPasteboard = .general
    var readAccessibility: (FocusSnapshot) async -> AccessibilitySelection = { target in
        await withCheckedContinuation { continuation in
            // Чтение блокирующее и может ждать чужое приложение
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: AccessibilitySelectionReader.read(pid: target.pid))
            }
        }
    }
    var sendCopy: (pid_t) -> Void = { InsertionService.shared.postCommand(.copy, to: $0) }
    var sendPaste: (pid_t) -> Bool = { InsertionService.shared.postCommand(.paste, to: $0) }
    var frontmostPid: () -> pid_t? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
    var isSecureInput: () -> Bool = { InsertionService.shared.isSecureInputActive }
    /// Сколько секунд назад человек нажал клавишу или кнопку мыши. Отправленные программой ⌘C сюда не входят.
    var secondsSinceInput: () -> TimeInterval = {
        [CGEventType.keyDown, .leftMouseDown, .rightMouseDown]
            .map { CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: $0) }.min() ?? .infinity
    }
    var copyTimeout: TimeInterval = 0.3
    /// Сколько приложению нужно, чтобы забрать текст из буфера после ⌘V.
    var pasteSettle: TimeInterval = 0.8
    var focusReturn: TimeInterval = 0.15

    /// Редакторы кода без выделения копируют по ⌘C целую строку.
    static func copiesLineWithoutSelection(_ bundleId: String?) -> Bool {
        guard let id = bundleId?.lowercased() else { return false }
        return ["com.microsoft.vscode", "com.todesktop.", "com.google.antigravity", "com.exafunction.windsurf",
                "com.jetbrains.", "dev.zed.", "com.sublimetext.", "com.apple.dt.xcode"].contains { id.hasPrefix($0) }
    }

    func read(_ target: FocusSnapshot) async -> Result<SelectedText, EditRefusal> {
        guard !isSecureInput() else { return .failure(.secureInput) }
        var answer = await readAccessibility(target)
        let isEditor = Self.copiesLineWithoutSelection(target.bundleIdentifier)
        if case .silent = answer, isEditor {
            await nap(0.3)
            answer = await readAccessibility(target)
        }
        switch answer {
        case .text(let text, let range, let bounds, _):
            return checked(SelectedText(text: text, target: target, range: range, bounds: bounds))
        case .empty:
            return .failure(.nothingSelected)
        case .secure:
            return .failure(.secureInput)
        case .silent:
            guard !isEditor else { return .failure(.unreadable) }
            guard let text = await copySelection(from: target.pid) else { return .failure(.nothingSelected) }
            return checked(SelectedText(text: text, target: target))
        }
    }

    private func checked(_ selection: SelectedText) -> Result<SelectedText, EditRefusal> {
        if selection.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .failure(.nothingSelected) }
        return selection.text.count > Self.maxCharacters ? .failure(.tooLong) : .success(selection)
    }

    /// Ставит новый текст на место выделенного. `false` — трогать ничего не стали.
    func replace(_ selection: SelectedText, with text: String) async -> Bool {
        // Окно с результатом только что закрылось: приложению нужно вернуть себе клавиатуру
        await nap(focusReturn)
        guard frontmostPid() == selection.target.pid, !isSecureInput(), await isReady(for: selection) else { return false }
        // Ответ нужен сразу после ⌘V, а место в очереди занято до возврата буфера: иначе ждущее чтение
        // запомнило бы вставленный текст как прежний
        return await withCheckedContinuation { answer in
            PasteboardQueue.add(pasteboard) { await paste(text, to: selection.target.pid) { answer.resume(returning: $0) } }
        }
    }

    /// `onSent` вызывается один раз: ушла ли вставка.
    private func paste(_ text: String, to pid: pid_t, onSent: (Bool) -> Void) async {
        // Пока подходила очередь, впереди могло оказаться другое приложение
        guard frontmostPid() == pid, !isSecureInput() else { return onSent(false) }
        let saved = PasteboardSnapshot(pasteboard)
        InsertionService.shared.copyToPasteboard(text: text, pasteboard: pasteboard)
        let ours = pasteboard.changeCount
        guard sendPaste(pid) else {
            saved.restore(to: pasteboard)
            return onSent(false)
        }
        onSent(true)
        await nap(pasteSettle)
        // Человек успел скопировать своё: его буфер важнее прежнего
        if pasteboard.changeCount == ours { saved.restore(to: pasteboard) }
    }

    private func isReady(for selection: SelectedText) async -> Bool {
        guard selection.isCursor else { return await isStillSelected(selection) }
        switch await readAccessibility(selection.target) {
        // Курсор могли переставить в поле пароля того же приложения
        case .secure: return false
        // Пока модель писала, выделили текст: вставка стёрла бы его
        case .text(let text, _, _, let isEditable): return isEditable && text.allSatisfy(\.isWhitespace)
        case .empty, .silent: return true
        }
    }

    private func isStillSelected(_ selection: SelectedText) async -> Bool {
        switch await readAccessibility(selection.target) {
        case .text(let text, let range, _, let isEditable):
            if let before = selection.range, let range, before != range { return false }
            return isEditable && Self.isSame(text, selection.text)
        case .empty, .secure:
            return false
        case .silent(let wakesUp):
            // Обычное приложение без поля под фокусом: выделено сообщение в ленте, вставлять некуда
            guard wakesUp, !Self.copiesLineWithoutSelection(selection.target.bundleIdentifier),
                  let text = await copySelection(from: selection.target.pid) else { return false }
            return Self.isSame(text, selection.text)
        }
    }

    /// ⌘C и Accessibility по-разному отдают переносы строк, поэтому пробелы не сравниваются.
    static func isSame(_ a: String, _ b: String) -> Bool {
        a.filter { !$0.isWhitespace } == b.filter { !$0.isWhitespace }
    }

    /// Копирует выделенное и сразу возвращает прежний буфер. Пусто, если приложение ничего не скопировало.
    private func copySelection(from pid: pid_t) async -> String? {
        await PasteboardQueue.add(pasteboard) { await copyNow(from: pid) }.value
    }

    private func copyNow(from pid: pid_t) async -> String? {
        LateCopyWatch.cancel(pasteboard)
        let saved = PasteboardSnapshot(pasteboard)
        let before = pasteboard.changeCount
        sendCopy(pid)
        let sent = Date()
        let deadline = sent.addingTimeInterval(copyTimeout)
        while pasteboard.changeCount == before, Date() < deadline { await nap(0.02) }
        guard pasteboard.changeCount != before else {
            // Медленное приложение может скопировать позже: прежний буфер вернётся и тогда
            LateCopyWatch.start(pasteboard, Task { @MainActor in
                for _ in 0..<20 {
                    await nap(0.05)
                    guard !Task.isCancelled else { return }
                    guard pasteboard.changeCount != before else { continue }
                    // После ⌘C человек сам нажимал клавиши или мышь: в буфере, вероятно, его текст
                    if secondsSinceInput() > Date().timeIntervalSince(sent) { saved.restore(to: pasteboard) }
                    return
                }
            })
            return nil
        }
        let text = pasteboard.string(forType: .string)
        saved.restore(to: pasteboard)
        return text
    }

    private func nap(_ seconds: TimeInterval) async {
        try? await Task.sleep(for: .seconds(seconds))
    }
}

/// Блокирующее чтение выделения из дерева Accessibility.
enum AccessibilitySelectionReader {
    private static let timeout: Float = 0.25
    private static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXTextView", "AXComboBox", "AXSearchField"]

    static func read(pid: pid_t) -> AccessibilitySelection {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        let wakesUp = ManualAccessibilityTracker.shared.enableOnce(for: app, pid: pid)
        guard let focused = attribute(app, kAXFocusedUIElementAttribute), CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            return .silent(wakesUp: wakesUp)
        }
        let element = focused as! AXUIElement
        AXUIElementSetMessagingTimeout(element, timeout)
        if attribute(element, kAXSubroleAttribute) as? String == kAXSecureTextFieldSubrole { return .secure }
        guard let text = attribute(element, kAXSelectedTextAttribute) as? String else { return .silent(wakesUp: wakesUp) }
        guard !text.isEmpty else { return .empty }

        var range: CFRange?
        if let value = attribute(element, kAXSelectedTextRangeAttribute), CFGetTypeID(value) == AXValueGetTypeID() {
            var found = CFRange()
            if AXValueGetValue(value as! AXValue, .cfRange, &found) { range = found }
        }
        let role = attribute(element, kAXRoleAttribute) as? String ?? ""
        return .text(
            text,
            range: range.map { NSRange(location: $0.location, length: $0.length) },
            bounds: range.flatMap { bounds(of: $0, in: element) },
            isEditable: textRoles.contains(role) && !isReadOnly(element)
        )
    }

    /// Поле только для чтения не даёт менять ни значение, ни выделенный текст.
    private static func isReadOnly(_ element: AXUIElement) -> Bool {
        let answers = [kAXValueAttribute, kAXSelectedTextAttribute].map { name -> Bool? in
            var settable: DarwinBoolean = false
            guard AXUIElementIsAttributeSettable(element, name as CFString, &settable) == .success else { return nil }
            return settable.boolValue
        }
        return !answers.contains { $0 != false }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }

    /// Accessibility считает от верха главного экрана вниз, AppKit от его низа вверх.
    private static func bounds(of range: CFRange, in element: AXUIElement) -> CGRect? {
        var range = range
        var result: CFTypeRef?
        guard let parameter = AXValueCreate(.cfRange, &range),
              AXUIElementCopyParameterizedAttributeValue(
                element, kAXBoundsForRangeParameterizedAttribute as CFString, parameter, &result) == .success,
              let result, CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(result as! AXValue, .cgRect, &rect), rect.width > 0, rect.height > 0 else { return nil }
        rect.origin.y = CGDisplayBounds(CGMainDisplayID()).height - rect.maxY
        return rect
    }
}

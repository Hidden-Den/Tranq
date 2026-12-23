import SwiftUI
import AppKit

/// Что показывает меню в строке меню. Собирается из состояния приложения, поэтому проверяется без самого меню.
struct MenuBarContent: Equatable {
    /// Последняя запись истории: что показать и что можно вставить.
    struct LastRecord: Equatable {
        /// Начало текста одной строкой.
        let snippet: String
        /// Итог. `nil`, если вставлять нечего.
        let text: String?
        /// Сказанное, если оно отличается от итога.
        let spoken: String?
    }

    var isRecording = false
    var issue: PermissionIssue?
    var isHistoryLocked = false
    var last: LastRecord?

    static let snippetLimit = 32

    static func resolve(isRecording: Bool, issue: PermissionIssue?, lock: HistoryLockState, newest: TranscriptionItem?) -> MenuBarContent {
        // Во время записи нужны только её пункты
        if isRecording { return MenuBarContent(isRecording: true) }
        // Состояние замка проверяется раньше записи: текст запертой истории в меню не попадает ни при каких данных
        if lock.hidesHistory { return MenuBarContent(issue: issue, isHistoryLocked: true) }
        return MenuBarContent(issue: issue, last: newest.map(lastRecord))
    }

    static func lastRecord(_ item: TranscriptionItem) -> LastRecord {
        let isBlank = item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let spoken = item.showsSpokenToggle ? item.spokenText : nil
        let shown = isBlank ? (spoken ?? String(localized: "Речь не распознана")) : item.text
        return LastRecord(snippet: snippet(shown), text: isBlank ? nil : item.text, spoken: spoken)
    }

    static func snippet(_ text: String) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard line.count > snippetLimit else { return line }
        return line.prefix(snippetLimit).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// Меню открывают, когда что-то пошло не так или нужно окно: последняя запись, доступы, замок.
struct MenuBarMenu: View {
    @ObservedObject private var audioCapture = AudioCapture.shared
    @ObservedObject private var history = HistoryStore.shared
    @ObservedObject private var lock = HistoryLockCoordinator.shared
    @ObservedObject private var permissions = PermissionManager.shared
    @ObservedObject private var preferences = AppPreferences.shared

    var body: some View {
        MenuBarItems(content: .resolve(
            isRecording: audioCapture.isRecording,
            issue: .current(isMicGranted: permissions.isMicGranted,
                            isAccessibilityGranted: permissions.isAccessibilityGranted,
                            autoPaste: preferences.autoPasteEnabled),
            lock: lock.state,
            newest: history.items.first
        ))
    }
}

struct MenuBarItems: View {
    let content: MenuBarContent

    var body: some View {
        if content.isRecording {
            Button("Закончить запись") { AudioCapture.shared.stopRecording() }
            Button("Отменить") { AudioCapture.shared.cancelRecording() }
                .keyboardShortcut(.escape, modifiers: [])
            Divider()
        }
        if let issue = content.issue {
            Button { issue.resolve() } label: {
                Image(nsImage: Self.warningDot)
                Text(issue == .microphone ? "Разрешить микрофон…" : "Разрешить вставку…")
            }
            Divider()
        }
        if content.isHistoryLocked {
            Button("Отпереть историю…") { Self.unlock() }
            Divider()
        }
        if let last = content.last {
            Section("Последняя запись") {
                Text(verbatim: last.snippet)
                if let text = last.text {
                    Button("Вставить ещё раз") { RepeatInsertion.paste(text) }
                    Button("Скопировать") { RepeatInsertion.copy(text) }
                }
                if let spoken = last.spoken {
                    Button("Вставить без обработки") { RepeatInsertion.paste(spoken) }
                }
            }
            Divider()
        }
        Button("Открыть Tranq") { MainWindowController.shared.showMainWindow() }
        Button("Завершить") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }

    /// Замок открывает Touch ID. Если ключ не читается, решать нечего без объяснения: его показывает окно.
    private static func unlock() {
        Task { @MainActor in
            let lock = HistoryLockCoordinator.shared
            if lock.state == .locked { await lock.unlock() }
            if lock.state == .keyUnavailable {
                MainWindowController.shared.showMainWindow {
                    NotificationCenter.default.post(name: .openAppSection, object: AppSection.history)
                }
            }
        }
    }

    /// Меню рисует значки одним цветом, поэтому точка — готовая картинка.
    private static let warningDot: NSImage = {
        let image = NSImage(size: NSSize(width: 8, height: 8), flipped: false) { rect in
            NSColor(Color.uiAmber).setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.isTemplate = false
        return image
    }()
}

/// Повторная вставка готового текста из меню и из заметки. Цель — приложение, активное сейчас,
/// а не то, где шла диктовка.
enum RepeatInsertion {
    /// Сколько ждать, пока закроется меню или спрячется окно Tranq и фокус вернётся в поле.
    static let menuDelay: TimeInterval = 0.15
    static let hideDelay: TimeInterval = 0.35

    /// Всё, чем вставка трогает систему. Подменяется в тестах.
    struct Environment {
        var isOwnAppActive: () -> Bool = { NSApp.isActive }
        var hideApp: () -> Void = { NSApp.hide(nil) }
        var schedule: (TimeInterval, @escaping () -> Void) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
        /// История успела запереться, пока закрывалось меню или спал Mac.
        var isHistoryHidden: () -> Bool = { HistoryStore.shared.lockState.hidesHistory }
        var captureFocus: () -> FocusSnapshot? = { InsertionService.shared.captureFocus() }
        var insert: (String, FocusSnapshot?, @escaping (InsertionResult) -> Void) -> Void = { text, target, done in
            InsertionService.shared.paste(text: text, target: target, autoPasteEnabled: true, completion: done)
        }
        /// Вставить не вышло, текст в буфере: окошко говорит об этом, как после обычной диктовки.
        var announce: (InsertionResult, FocusSnapshot?) -> Void = { result, target in
            guard !AudioCapture.shared.isRecording, !DictationOverlay.shared.isVisible else { return }
            DictationOverlay.shared.announce(.insertion(result, appName: target?.appName, notice: nil), rule: "")
        }
    }

    static func paste(_ text: String, environment: Environment = Environment()) {
        // Впереди сам Tranq: прячем его, и активным становится приложение под ним
        let isOwn = environment.isOwnAppActive()
        if isOwn { environment.hideApp() }
        environment.schedule(isOwn ? hideDelay : menuDelay) {
            guard !environment.isHistoryHidden() else { return }
            // Tranq не спрятался или его открыли снова: в своё окно не вставляем, текст останется в буфере
            let target = environment.captureFocus().flatMap { $0.pid == ProcessInfo.processInfo.processIdentifier ? nil : $0 }
            environment.insert(text, target) { result in
                if result != .pasted { environment.announce(result, target) }
            }
        }
    }

    static func copy(_ text: String) {
        InsertionService.shared.copyToPasteboard(text: text, markTransient: false)
        SoundEffect.playCopy()
    }
}

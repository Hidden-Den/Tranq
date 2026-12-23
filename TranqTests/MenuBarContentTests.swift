import Testing
import Foundation
@testable import Tranq

/// Состояния меню в строке меню.
struct MenuBarContentTests {
    private let item = TranscriptionItem(date: "d", text: "Подними под в Kubernetes.", duration: "3 сек", spokenText: "ну подними под в кубернетис")

    private func resolve(isRecording: Bool = false, issue: PermissionIssue? = nil, lock: HistoryLockState = .off,
                         newest: TranscriptionItem?) -> MenuBarContent {
        .resolve(isRecording: isRecording, issue: issue, lock: lock, newest: newest)
    }

    @Test func normalMenuOffersBothTexts() {
        let content = resolve(newest: item)
        #expect(content.last == .init(snippet: item.text, text: item.text, spoken: item.spokenText))
        #expect(!content.isRecording && !content.isHistoryLocked && content.issue == nil)
        #expect(resolve(lock: .unlocked, newest: item).last != nil)
    }

    @Test func recordingLeavesOnlyItsOwnItems() {
        #expect(resolve(isRecording: true, issue: .microphone, lock: .locked, newest: item) == MenuBarContent(isRecording: true))
    }

    /// Запись ещё в памяти, но замок закрыт: её текста в меню нет.
    @Test(arguments: [HistoryLockState.locked, .keyUnavailable]) func lockedHistoryHidesText(lock: HistoryLockState) {
        let content = resolve(issue: .accessibility, lock: lock, newest: item)
        #expect(content == MenuBarContent(issue: .accessibility, isHistoryLocked: true))
    }

    @Test func missingAccessKeepsLastRecord() {
        let content = resolve(issue: .microphone, newest: item)
        #expect(content.issue == .microphone && content.last != nil)
    }

    @Test func emptyHistoryHasNoRecord() {
        #expect(resolve(newest: nil) == MenuBarContent())
    }

    @Test func spokenItemOnlyWhenDifferent() {
        #expect(resolve(newest: .init(date: "d", text: "а", duration: "1 сек", spokenText: "а")).last?.spoken == nil)
        #expect(resolve(newest: .init(date: "d", text: "а", duration: "1 сек")).last?.spoken == nil)
    }

    /// Пустой итог вставить нельзя, а сказанное можно.
    @Test func blankResultOffersSpokenOnly() {
        let last = resolve(newest: .init(date: "d", text: " ", duration: "1 сек", spokenText: "ну да")).last
        #expect(last == .init(snippet: "ну да", text: nil, spoken: "ну да"))
        let silent = resolve(newest: .init(date: "d", text: "", duration: "1 сек")).last
        #expect(silent?.text == nil && silent?.spoken == nil && silent?.snippet.isEmpty == false)
    }

    @Test func snippetIsOneShortLine() {
        #expect(MenuBarContent.snippet("один\n\nдва\tтри") == "один два три")
        let long = MenuBarContent.snippet(String(repeating: "слово ", count: 20))
        #expect(long.hasSuffix("…") && long.count <= MenuBarContent.snippetLimit + 1 && !long.contains(" …"))
    }

    @Test func accessibilityMattersOnlyForAutoPaste() {
        #expect(PermissionIssue.current(isMicGranted: false, isAccessibilityGranted: false, autoPaste: true) == .microphone)
        #expect(PermissionIssue.current(isMicGranted: true, isAccessibilityGranted: false, autoPaste: true) == .accessibility)
        #expect(PermissionIssue.current(isMicGranted: true, isAccessibilityGranted: false, autoPaste: false) == nil)
        #expect(PermissionIssue.current(isMicGranted: true, isAccessibilityGranted: true, autoPaste: true) == nil)
    }
}

/// Повторная вставка идёт в приложение, активное после закрытия меню или скрытия Tranq.
struct RepeatInsertionTests {
    private final class Log { var steps: [String] = []; var delay: TimeInterval = 0; var frontmost = "Telegram"; var work: (() -> Void)?; var pid: pid_t = 1; var isHidden = false }

    private func environment(_ log: Log, isOwn: Bool, result: InsertionResult) -> RepeatInsertion.Environment {
        .init(isOwnAppActive: { isOwn },
              hideApp: { log.steps.append("hide") },
              schedule: { log.delay = $0; log.work = $1 },
              isHistoryHidden: { log.isHidden },
              captureFocus: { FocusSnapshot(pid: log.pid, bundleIdentifier: nil, appName: log.frontmost) },
              insert: { text, target, done in log.steps.append("\(text) → \(target?.appName ?? "?")"); done(result) },
              announce: { _, target in log.steps.append("announce \(target?.appName ?? "?")") })
    }

    @Test func menuPastesIntoFrontmostApp() {
        let log = Log()
        RepeatInsertion.paste("текст", environment: environment(log, isOwn: false, result: .pasted))
        #expect(log.steps.isEmpty)
        log.frontmost = "Заметки"
        log.work?()
        #expect(log.steps == ["текст → Заметки"])
        #expect(log.delay == RepeatInsertion.menuDelay)
    }

    @Test func ownWindowHidesFirst() {
        let log = Log()
        RepeatInsertion.paste("текст", environment: environment(log, isOwn: true, result: .pasted))
        log.work?()
        #expect(log.steps == ["hide", "текст → Telegram"])
        #expect(log.delay == RepeatInsertion.hideDelay)
    }

    /// Вставить не вышло: молчать нельзя, текст остался в буфере.
    @Test func failedPasteIsAnnounced() {
        let log = Log()
        RepeatInsertion.paste("текст", environment: environment(log, isOwn: false, result: .accessibilityDenied))
        log.work?()
        #expect(log.steps == ["текст → Telegram", "announce Telegram"])
    }

    /// История заперлась между нажатием и вставкой: текст наружу не уходит.
    @Test func lockDuringDelayStopsPaste() {
        let log = Log()
        RepeatInsertion.paste("текст", environment: environment(log, isOwn: false, result: .pasted))
        log.isHidden = true
        log.work?()
        #expect(log.steps.isEmpty)
    }

    /// Впереди остался сам Tranq: цели нет, текст ляжет в буфер.
    @Test func neverTargetsOwnWindow() {
        let log = Log()
        log.pid = ProcessInfo.processInfo.processIdentifier
        RepeatInsertion.paste("текст", environment: environment(log, isOwn: true, result: .copied))
        log.work?()
        #expect(log.steps == ["hide", "текст → ?", "announce ?"])
    }

    @Test func secondPasteWaitsForFirst() {
        var gate = PasteGate()
        let start = Date()
        #expect(gate.enter(now: start) == 0)
        #expect(gate.enter(now: start.addingTimeInterval(0.1)) > 0)
        #expect(gate.enter(now: start.addingTimeInterval(PasteGate.hold)) == 0)
    }
}

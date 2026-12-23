import Testing
import Foundation
import Combine
@testable import Tranq

/// Список записей: поиск, выбор и короткие даты.
@MainActor
struct HistoryBrowserTests {
    private func make(_ texts: [String]) -> (HistoryStore, HistoryBrowser) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("HistoryBrowserTests-\(UUID().uuidString)", isDirectory: true)
        let store = HistoryStore(directory: folder, saveDelay: 0)
        store.items = texts.map { TranscriptionItem(date: "24.12.2026, 12:00", text: $0, duration: "2 сек", isUnread: true) }
        return (store, HistoryBrowser(store: store, delay: 0))
    }

    private func wait(_ browser: HistoryBrowser) async throws {
        for _ in 0..<300 where browser.isSearching { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!browser.isSearching)
    }

    @Test func searchIgnoresCaseAndClears() async throws {
        let (_, browser) = make(["Собери отчёт", "Встреча в пять"])
        #expect(browser.visibleItems.count == 2)
        browser.query = "ОТЧЕТ"
        try await wait(browser)
        #expect(browser.visibleItems.map(\.text) == ["Собери отчёт"])
        browser.query = ""
        #expect(browser.visibleItems.count == 2)
    }

    @Test func deletedNoteLeavesFoundList() async throws {
        let (store, browser) = make(["Собери отчёт", "Отчёт готов"])
        browser.query = "отчёт"
        try await wait(browser)
        store.items.remove(at: 0)
        #expect(browser.visibleItems.map(\.text) == ["Отчёт готов"])
    }

    /// Список смотрит только на `HistoryBrowser`, поэтому о новой записи он узнаёт через него.
    @Test func newNoteRefreshesListAndSearch() async throws {
        let (store, browser) = make(["Собери отчёт"])
        var changes = 0
        let watch = browser.objectWillChange.sink { _ in changes += 1 }
        store.insert(TranscriptionItem(date: "24.12.2026, 12:01", text: "Новый отчёт", duration: "2 сек"))
        #expect(changes > 0)
        browser.query = "новый"
        try await wait(browser)
        store.insert(TranscriptionItem(date: "24.12.2026, 12:02", text: "Новый созвон", duration: "2 сек"))
        for _ in 0..<300 where browser.visibleItems.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(browser.visibleItems.map(\.text) == ["Новый созвон", "Новый отчёт"])
        watch.cancel()
    }

    @Test func lastQueryWinsRace() async throws {
        let (store, browser) = make(["Отчёт"])
        browser.query = "отчёт"
        browser.query = "созвон"
        store.items = [TranscriptionItem(date: "24.12.2026, 12:03", text: "Созвон", duration: "2 сек")]
        browser.query = "отчёт"
        try await wait(browser)
        #expect(browser.visibleItems.isEmpty)
    }

    @Test func selectionMarksNoteAsRead() {
        let (store, browser) = make(["Собери отчёт"])
        browser.select(store.items[0].id)
        #expect(browser.selected?.text == "Собери отчёт")
        #expect(store.items[0].isUnread == false)
    }

    /// Замок закрылся: ни поиска, ни выбранной записи.
    @Test func resetForgetsEverything() async throws {
        let (store, browser) = make(["Собери отчёт"])
        browser.select(store.items[0].id)
        browser.query = "отчёт"
        browser.reset()
        #expect(browser.query.isEmpty && browser.selected == nil && !browser.isSearching)
    }

    @Test func listDateIsShort() throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = TranscriptionItem.dateFormat
        let now = try #require(formatter.date(from: "01.01.2027, 12:00"))
        #expect(HistoryDate.listLabel("01.01.2027, 09:05", now: now) == "09:05")
        let yesterday = HistoryDate.listLabel("31.12.2026, 23:10", now: now)
        #expect(yesterday.hasSuffix("23:10") && yesterday != "23:10" && !yesterday.contains("2026"))
        #expect(HistoryDate.listLabel("20.12.2026, 08:00", now: now).contains("2026"))
        #expect(!HistoryDate.title("01.01.2027, 09:05", now: now).contains("2027"))
        #expect(HistoryDate.listLabel("не дата", now: now) == "не дата")
    }
}

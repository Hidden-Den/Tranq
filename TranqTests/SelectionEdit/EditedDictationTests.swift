import Testing
import Foundation
@testable import Tranq

/// Правка голосом в истории: в заметке диктовки остаются распознанное, обработанное и итог.
struct EditedDictationTests {
    private func makeStore(_ items: [TranscriptionItem]) -> HistoryStore {
        let store = HistoryStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("edits-\(UUID().uuidString)"), saveDelay: 0)
        items.reversed().forEach(store.insert)
        return store
    }

    private func dictation(_ text: String, spoken: String, ago: TimeInterval = 60) -> TranscriptionItem {
        TranscriptionItem(date: "d", text: text, duration: "5 сек", spokenText: spoken, createdAt: Date().addingTimeInterval(-ago))
    }

    @Test func wholeDictationKeepsAllThreeTexts() {
        let note = dictation("Подними под в кубернетис.", spoken: "ну подними под в кубернетис")
        let store = makeStore([note])
        store.recordEdit(of: " Подними под  в кубернетис.\n", result: "Подними под в Kubernetes.\n", command: "исправь термин")
        #expect(store.items.count == 1)
        #expect(store.items[0].id == note.id)
        #expect(store.items[0].spokenText == "ну подними под в кубернетис")
        #expect(store.items[0].sourceText == "Подними под в кубернетис.")
        #expect(store.items[0].text == "Подними под в Kubernetes.")
        #expect(store.items[0].duration == "5 сек")
        #expect(NoteText.available(for: store.items[0]) == [.result, .processed, .spoken])
    }

    @Test func partOfDictationIsReplacedInside() {
        let store = makeStore([dictation("Подними под в кубернетис сегодня.", spoken: "с")])
        store.recordEdit(of: "кубернетис", result: "Kubernetes", command: "к")
        #expect(store.items.count == 1)
        #expect(store.items[0].text == "Подними под в Kubernetes сегодня.")
        #expect(store.items[0].sourceText == "Подними под в кубернетис сегодня.")
    }

    /// Внутри другого слова совпадение не считается, целое слово рядом остаётся единственным.
    @Test func wholeWordIsReplacedNextToLongerOne() {
        let store = makeStore([dictation("Отчёты и «отчёт», порт 80", spoken: "с")])
        store.recordEdit(of: "отчёт", result: "доклад", command: "к")
        #expect(store.items.map(\.text) == ["Отчёты и «доклад», порт 80"])
    }

    @Test func secondEditKeepsFirstProcessedText() {
        let store = makeStore([dictation("раз два", spoken: "ну раз два")])
        store.recordEdit(of: "раз два", result: "раз, два", command: "запятые")
        store.recordEdit(of: "раз, два", result: "один, два", command: "замени")
        #expect(store.items[0].sourceText == "раз два")
        #expect(store.items[0].text == "один, два")
        #expect(store.items[0].command == "запятые · замени")
    }

    /// Чужой текст, старая диктовка, повтор и слово из двух заметок не должны менять чужую заметку.
    @Test func doubtfulMatchBecomesSeparateNote() {
        let cases: [([TranscriptionItem], String)] = [
            ([dictation("Привет, как дела", spoken: "с")], "совсем другой текст"),
            ([dictation("Привет, как дела", spoken: "с", ago: 25 * 3600)], "Привет, как дела"),
            ([dictation("Привет, как дела", spoken: "с", ago: 3600)], "Привет"),
            ([dictation("отчёт и ещё отчёт", spoken: "с")], "отчёт"),
            ([dictation("отчёт готов", spoken: "с"), dictation("жду отчёт", spoken: "с")], "отчёт"),
            ([dictation("транспорт приехал", spoken: "с")], "порт"),
            ([dictation("да и нет", spoken: "с")], "да"),
            ([TranscriptionItem(date: "d", text: "ручная заметка", duration: "—")], "ручная заметка")
        ]
        for (notes, source) in cases {
            let store = makeStore(notes)
            store.recordEdit(of: source, result: "новое", command: "к")
            #expect(store.items.count == notes.count + 1, "\(source)")
            #expect(store.items[0].sourceText == source)
            #expect(Array(store.items.dropFirst()) == notes)
        }
    }

    @Test func ordinaryNotesShowTheSameTextsAsBefore() {
        #expect(NoteText.available(for: dictation("итог", spoken: "сказано")) == [.result, .spoken])
        #expect(NoteText.available(for: dictation("итог", spoken: "итог")) == [.result])
        let edit = TranscriptionItem(date: "d", text: "стало", duration: "—", sourceText: "было", command: "к")
        #expect(NoteText.available(for: edit) == [.result, .processed])
    }
}

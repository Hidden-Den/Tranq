import Testing
import AppKit
@testable import Tranq

private struct FakeBackend: EditBackend {
    var reply: String
    var onRequest: (String, String, Int) -> Void = { _, _, _ in }
    func complete(system: String, user: String, characters: Int) async throws -> String { onRequest(system, user, characters); return reply }
}

/// Отвечает по списку, потом сбоит.
private actor ReplyList: EditBackend {
    private var replies: [String]
    private(set) var asked: [String] = []
    init(_ replies: [String]) { self.replies = replies }
    func complete(system: String, user: String, characters: Int) async throws -> String {
        asked.append(user)
        guard !replies.isEmpty else { throw CleanupBackendError.empty }
        return replies.removeFirst()
    }
}

/// Новый текст по просьбе: запрос к модели и разбор ответа.
struct TextComposerTests {
    private func compose(_ reply: String) async throws -> String {
        try await TextComposer.compose("напиши", backend: FakeBackend(reply: reply))
    }

    @Test func modelGetsOnlyTheRequest() async throws {
        var asked: (system: String, user: String, characters: Int)?
        _ = try await TextComposer.compose("да", backend: FakeBackend(reply: "Да") { asked = ($0, $1, $2) })
        #expect(asked?.system == TextComposer.prompt)
        #expect(asked?.user == "<request>да</request>")
        // Срок не зависит от длины просьбы: ответ длиннее её
        #expect(asked?.characters == TextComposer.expectedCharacters)
        #expect(SelectionEditor.localTimeout(characters: TextComposer.expectedCharacters) >= 60)
    }

    @Test func wrappersAreRemoved() async throws {
        #expect(try await compose("<think>думаю</think>\n«Поздравляю!»\n") == "Поздравляю!")
        #expect(try await compose("«Альфа» и «Бета»") == "«Альфа» и «Бета»")
        #expect(try await compose("- раз\n- два") == "- раз\n- два")
    }

    private func compose(_ request: String, _ replies: [String]) async throws -> (text: String, asked: [String]) {
        let backend = ReplyList(replies)
        let text = try await TextComposer.compose(request, backend: backend)
        return (text, await backend.asked)
    }

    @Test func slotIsAskedAgain() async throws {
        let answer = try await compose("промпт", ["Проведи анализ [тема].", "Проведи анализ по теме ниже."])
        #expect(answer.text == "Проведи анализ по теме ниже.")
        #expect(answer.asked == [TextComposer.message("промпт"), TextComposer.message("промпт") + TextComposer.retryNote])
    }

    @Test func sentenceWithSlotIsDroppedAfterSecondTry() async throws {
        let stubborn = "Напиши пост. Стиль должен быть [стиль]. Добавь призыв."
        #expect(try await compose("промпт", [stubborn, stubborn]).text == "Напиши пост. Добавь призыв.")
        // Второй ответ не пришёл или пуст: остаётся первый
        #expect(try await compose("промпт", [stubborn]).text == "Напиши пост. Добавь призыв.")
        #expect(try await compose("промпт", [stubborn, "НЕТ ТЕКСТА"]).text == "Напиши пост. Добавь призыв.")
        #expect(TextComposer.withoutSlots("Проверь код на ошибки. [Вставить код].") == "Проверь код на ошибки.")
        #expect(TextComposer.withoutSlots("Код:\n[вставьте код]") == "Код:")
        #expect(TextComposer.withoutSlots("Привет, [имя]!") == "Привет!")
    }

    @Test func bracketsThatAreNotSlotsStay() async throws {
        for text in ["Массив [1, 2]", "a[index] = b[\"ключ\"]", "[ссылка](https://a.b)", "Тема: [оплата, доставка]"] {
            let answer = try await compose("напиши", [text])
            #expect(answer.text == text && answer.asked.count == 1)
        }
        let template = try await compose("сделай шаблон письма", ["Здравствуйте, [имя]!"])
        #expect(template.text == "Здравствуйте, [имя]!" && template.asked.count == 1)
    }

    @Test(arguments: ["НЕТ ТЕКСТА", " нет текста.\n", "«НЕТ ТЕКСТА»"]) func markMeansNothingToWrite(_ reply: String) async {
        await #expect(throws: TextComposer.Refusal.nothingToWrite) { try await compose(reply) }
    }

    @Test func similarTextIsNotTheMark() async throws {
        #expect(try await compose("В письме нет текста") == "В письме нет текста")
        await #expect(throws: CleanupBackendError.empty) { try await compose(" \n") }
    }

    /// Замер и приложение должны спрашивать модель одинаково.
    @Test func promptMatchesTheMeasuredOne() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/eval-compose-prompt.txt")
        let parts = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n---\n")
        let trim = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
        #expect(trim(TextComposer.prompt) == trim(parts[0]))
        #expect(TextComposer.message("{request}") == trim(parts[1]))
        #expect(TextComposer.prompt.contains(TextComposer.nothingMark))
        let script = try String(contentsOf: file.deletingLastPathComponent().appendingPathComponent("eval-compose.py"), encoding: .utf8)
        #expect(script.contains(TextComposer.retryNote.trimmingCharacters(in: .newlines)))
    }

    /// Исходного текста нет: карточка без пометок, высота считается по новому.
    @MainActor @Test func cardOfNewTextHasNoMarks() async {
        var outcomes: [EditOutcome] = []
        let target = FocusSnapshot(pid: 1, bundleIdentifier: nil, appName: "Т")
        let model = EditCardModel(proposal: .init(selection: .cursor(in: target), command: "к", result: "новый текст"),
                                  replace: { _ in false }, onClose: { outcomes.append($0) })
        #expect(model.marks.isEmpty && model.removedMarks.isEmpty)
        #expect(EditCardMetrics.bodyHeight(model.text, "") == EditCardMetrics.textHeight(model.text) + EditCardMetrics.textInset.height * 2)
        model.confirm()
        for _ in 0..<100 where !model.isNotReplaced { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(outcomes.isEmpty)
        model.confirm()
        #expect(outcomes == [.copied("новый текст")])
    }
}

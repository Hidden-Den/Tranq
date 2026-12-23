import Testing
import AppKit
@testable import Tranq

private struct FakeBackend: EditBackend {
    var reply: String
    var onRequest: (String, String, Int) -> Void = { _, _, _ in }
    func complete(system: String, user: String, characters: Int) async throws -> String { onRequest(system, user, characters); return reply }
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

    @Test func slotAtTheEndIsRemoved() async throws {
        #expect(try await compose("Проверь код на ошибки. [Вставить код].") == "Проверь код на ошибки.")
        #expect(try await compose("Код:\n[вставьте код]") == "Код:")
        #expect(try await compose("Массив [1, 2]") == "Массив [1, 2]")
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

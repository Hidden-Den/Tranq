import Testing
import Foundation
@testable import Tranq

/// Ошибки из разбора диктовок 11–22.12.2026.
struct DictationReviewTests {

    // MARK: - Ответ «Да,» и «Нет,» в начале речи

    @Test(arguments: [
        ("Да, могли, конечно, могли.", "Могли, конечно, могли.", "Да, могли, конечно, могли."),
        ("Да, в отличие от моего.", "В отличие от моего.", "Да, в отличие от моего."),
        ("Нет, мы не будем это, мы не будем делать доработку.", "Мы не будем делать доработку.", "Нет, мы не будем делать доработку."),
        ("Да, Waves у меня стоит.", "Waves у меня стоит.", "Да, Waves у меня стоит."),
    ])
    func droppedAnswerComesBack(_ input: String, _ output: String, _ expected: String) {
        #expect(ThoughtSynthesizer.restoringAnswer(output, input: input) == expected)
    }

    /// Ответ на месте, начало речи переписано или «да» это частица: текст модели не трогается.
    @Test(arguments: [
        ("Да, давайте сделаем.", "Да, давайте сделаем."),
        ("Да, потому что по факту нужно одно.", "Нужно одно."),
        ("Да там просто сервер упал.", "Там просто сервер упал."),
        ("Да, да, понял.", "Да, понял."),
        ("Да, нет, мы не будем.", "Нет, мы не будем."),
        ("Нет, да, давай завтра.", "Да, давай завтра."),
        ("Давай сделаем.", "Давай сделаем."),
        ("Да, э.", ""),
    ])
    func otherStartsAreKept(_ input: String, _ output: String) {
        #expect(ThoughtSynthesizer.restoringAnswer(output, input: input) == output)
    }

    @Test func cleanReturnsTheAnswer() async {
        let result = await ThoughtSynthesizer.shared.clean(
            "Да, давайте сделаем это завтра утром.", level: .clean, targetBundleId: nil, firedSpellings: [],
            language: .ru, backend: StubBackend(reply: "Давайте сделаем это завтра утром.")
        )
        #expect(result == CleanupResult(text: "Да, давайте сделаем это завтра утром.", fallback: nil))
    }

    // MARK: - Холодный запуск локальной модели

    @Test func waitsWhileTheModelIsStarting() async {
        var polls = 0
        let ready = await LocalLLMServer.waitUntilReady(timeout: 30, pollInterval: 0.001) {
            polls += 1
            return polls < 4 ? .starting : .ready
        }
        #expect(ready)
        #expect(polls == 4)
    }

    @Test func doesNotWaitForADeadServer() async {
        var polls = 0
        let ready = await LocalLLMServer.waitUntilReady(timeout: 30, pollInterval: 0.001) {
            polls += 1
            return .down
        }
        #expect(!ready)
        #expect(polls == 1)
    }

    @Test func givesUpAfterTheDeadline() async {
        #expect(await LocalLLMServer.waitUntilReady(timeout: 0.01, pollInterval: 0.001) { .starting } == false)
    }

    // MARK: - Случайное касание клавиши

    @Test func accidentalTapIsNotSpeech() {
        #expect(TranscriptionPipeline.isTooShortForSpeech(0.1))
        #expect(TranscriptionPipeline.isTooShortForSpeech(0.2))
        #expect(!TranscriptionPipeline.isTooShortForSpeech(0.6))
    }
}

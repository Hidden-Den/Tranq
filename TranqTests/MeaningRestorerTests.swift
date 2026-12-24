import Testing
import Foundation
@testable import Tranq

/// Потери и вставки модели из разбора диктовок 24.12.2026. Фразы придуманы по образцу настоящих.
struct MeaningRestorerTests {

    // MARK: - Потерянные слова

    @Test(arguments: [
        ("Да, всё работает, проверил уже.", "Да, всё работает, проверил.", "Да, всё работает, проверил уже."),
        ("Скачай плеер, он у меня стоит разве?", "Скачай плеер, он у меня стоит?", "Скачай плеер, он у меня стоит разве?"),
        ("Ночной режим тоже хочется включать быстрее.", "Ночной режим хочется включать быстрее.", "Ночной режим тоже хочется включать быстрее."),
        ("Я бы ещё, ну, поменял иконку.", "Я бы поменял иконку.", "Я бы ещё поменял иконку."),
        ("Я ничего не трогал только.", "Я ничего не трогал.", "Я ничего не трогал только."),
        // Модель поставила перед словом границу фразы: оно уходит к следующей
        ("Доделал ещё осталось поправить отчёт.", "Доделал, осталось поправить отчёт.", "Доделал, ещё осталось поправить отчёт."),
    ])
    func droppedWordComesBack(_ input: String, _ output: String, _ expected: String) {
        #expect(MeaningRestorer.restoringDroppedWords(output, input: input) == expected)
    }

    /// Слово повторено рядом, исправлено, стоит в начале предложения или соседи переписаны.
    @Test(arguments: [
        ("Я уже отправил уже письмо.", "Я уже отправил письмо."),
        ("Приходи во вторник, хотя ещё нет, в среду.", "Приходи в среду."),
        ("Готово. Ещё осталось проверить отчёт.", "Готово. Осталось проверить отчёт."),
        ("Доделал ещё осталось поправить отчёт.", "Доделал. Осталось поправить отчёт."),
        ("Надо это тоже как-то красиво оформить.", "Надо красиво это оформить."),
        ("Всё готово.", "Всё готово."),
        ("Уже.", ""),
    ])
    func otherLossesAreKept(_ input: String, _ output: String) {
        #expect(MeaningRestorer.restoringDroppedWords(output, input: input) == output)
    }

    // MARK: - Хвост вопроса

    @Test(arguments: [
        ("Письмо меняет цвет на тёмный, когда у нас тёмный экран и нет? И вообще, можно ли это поменять?",
         "Письмо меняет цвет на тёмный, когда у нас тёмный экран, и вообще, можно ли это поменять?",
         "Письмо меняет цвет на тёмный, когда у нас тёмный экран и нет? И вообще, можно ли это поменять?"),
        ("Отчёт уже отправили или нет?", "Отчёт уже отправили?", "Отчёт уже отправили или нет?"),
        ("Отчёт отправили или нет? Проверь почту.", "Отчёт отправили? Проверь почту.", "Отчёт отправили или нет? Проверь почту."),
        // Распознаватель оторвал хвост точкой вопроса
        ("Отправили отчёт? Или нет?", "Отправили отчёт?", "Отправили отчёт или нет?"),
    ])
    func droppedAlternativeComesBack(_ input: String, _ output: String, _ expected: String) {
        #expect(MeaningRestorer.restoringQuestionTail(output, input: input) == expected)
    }

    @Test(arguments: [
        ("Отчёт отправили или нет?", "Отчёт отправили или нет?"),
        ("Скажи, отправили отчёт или нет?", "Отправили ли отчёт?"),
        // Модель переставила слова: хвост разорвал бы предложение
        ("Отчёт отправили вчера или нет?", "Отправили вчера отчёт?"),
        ("Светлый или тёмный, скажи, он тёмный или нет?", "Скажи, он тёмный или светлый?"),
        ("Или нет, давай в среду?", "Давай в среду?"),
        ("Отправь отчёт или нет, лучше письмо.", "Отправь письмо."),
    ])
    func otherTailsAreKept(_ input: String, _ output: String) {
        #expect(MeaningRestorer.restoringQuestionTail(output, input: input) == output)
    }

    // MARK: - Отказ в начале

    @Test(arguments: [
        ("Не, не надо, я просто уточнил про отчёт.", "Я просто уточнил про отчёт.", "Не, не надо, я просто уточнил про отчёт."),
        ("Нет, не нужно. Я сам всё сделаю.", "Я сам всё сделаю.", "Нет, не нужно. Я сам всё сделаю."),
        ("Не надо, я сам.", "Я сам.", "Не надо, я сам."),
        ("Не, оставь прежний цвет.", "Оставь прежний цвет.", "Не, оставь прежний цвет."),
        ("Да нет, спрашивал про вторую модель.", "Спрашивал про вторую модель.", "Да нет, спрашивал про вторую модель."),
    ])
    func droppedRefusalComesBack(_ input: String, _ output: String, _ expected: String) {
        #expect(ThoughtSynthesizer.restoringAnswer(output, input: input) == expected)
    }

    @Test(arguments: [
        ("Не, не надо, я уточнил.", "Не надо, я уточнил."),
        ("Не надо, нет, надо сделать.", "Надо сделать."),
        ("Не, нет, не сегодня.", "Нет, не сегодня."),
    ])
    func otherRefusalsAreKept(_ input: String, _ output: String) {
        #expect(ThoughtSynthesizer.restoringAnswer(output, input: input) == output)
    }

    // MARK: - Вставки модели

    @Test(arguments: [
        ("Я могу сказать ему типа не знаю тут накидай мне короткий план.",
         "Я могу сказать ему, например, \"накидай мне короткий план\".",
         "Я могу сказать ему, накидай мне короткий план."),
        ("Типа выбрать другой цвет.", "Например, выбрать другой цвет.", "Выбрать другой цвет."),
        ("Можно взять типа синий.", "Можно взять например синий.", "Можно взять синий."),
        ("Напиши ему привет от меня.", "Напиши ему «привет» от меня.", "Напиши ему привет от меня."),
        ("Типа выбрать другой цвет.", "Например, «выбрать другой цвет».", "Выбрать другой цвет."),
        ("Ошибки код 404 и код 500.", "Ошибки \"код 404\" и \"код 500\".", "Ошибки код 404 и код 500."),
    ])
    func inventedWordsAndQuotesGo(_ input: String, _ output: String, _ expected: String) {
        #expect(MeaningRestorer.removingInventions(output, input: input) == expected)
    }

    /// Сказанное «например» и его синонимы, кавычки распознавателя и дюймы остаются.
    @Test(arguments: [
        ("Например, возьми синий.", "Например, возьми синий."),
        ("Допустим, возьми синий.", "Например, возьми синий."),
        ("Он пишет: \"Очистка\". Это странно.", "Он пишет: «Очистка». Это странно."),
        ("Монитор на 27 дюймов.", "Монитор на 27\"."),
        ("Монитор на 27 дюймов или 32 дюйма.", "Монитор на 27\" или 32\"."),
    ])
    func spokenExamplesStay(_ input: String, _ output: String) {
        #expect(MeaningRestorer.removingInventions(output, input: input) == output)
    }

    // MARK: - Весь путь

    @Test func cleanAppliesRestoration() async {
        let result = await ThoughtSynthesizer.shared.clean(
            "Ну, я это письмо проверил уже.", level: .clean, targetBundleId: nil, firedSpellings: [],
            language: .ru, backend: StubBackend(reply: "Я это письмо проверил.")
        )
        #expect(result == CleanupResult(text: "Я это письмо проверил уже.", fallback: nil))
    }

    /// Тон меняет слова по задаче: возвращать прежние нельзя.
    @Test func toneIsNotRestored() {
        #expect(MeaningRestorer.restore("Я это письмо проверил.", input: "Я это письмо проверил уже.", level: .rewrite(tone: "деловой"))
            == "Я это письмо проверил.")
    }

    // MARK: - Отклонённый кусок

    /// Модель потеряла число в одном предложении. Остальное чистится вторым заходом по половинам,
    /// а как сказано вставляется только половина с потерей.
    @Test func rejectedPieceIsCleanedByHalves() async {
        let backend = ScriptedPieceBackend { piece in
            piece.replacingOccurrences(of: "Ну, короче, ", with: "").replacingOccurrences(of: ", а теперь их 3", with: "")
        }
        let result = await ThoughtSynthesizer.shared.clean(
            "Ну, короче, отправь отчёт сегодня вечером. Раньше кнопок не было вообще, а теперь их 3.",
            level: .clean, targetBundleId: nil, firedSpellings: [], language: .ru, backend: backend)
        #expect(result == CleanupResult(
            text: "отправь отчёт сегодня вечером. Раньше кнопок не было вообще, а теперь их 3.", fallback: nil))
        #expect(backend.calls == 3)
    }

    /// Обе половины отклонены: текст этапа 1 и первая причина, третьего захода нет.
    @Test func bothHalvesRejectedKeepTheReason() async {
        let backend = ScriptedPieceBackend { $0.replacingOccurrences(of: "7", with: "").replacingOccurrences(of: "8", with: "") }
        let speech = "Открой раздел 7 в настройках сайта. Потом закрой раздел 8 в настройках сайта."
        let result = await ThoughtSynthesizer.shared.clean(
            speech, level: .clean, targetBundleId: nil, firedSpellings: [], language: .ru, backend: backend)
        #expect(result == CleanupResult(text: speech, fallback: .rejected("Пропущено исходное число 7")))
        #expect(backend.calls == 3)
    }

    @Test func halvesPreferParagraphAndSkipShortPieces() {
        let paragraphs = TranscriptChunker.halves("Первое предложение про один отчёт. Второе предложение.\n\nТретье предложение про другой отчёт.")
        #expect(paragraphs?.first == "Первое предложение про один отчёт. Второе предложение.")
        #expect(paragraphs?.gap == "\n\n")
        #expect(paragraphs?.second == "Третье предложение про другой отчёт.")
        #expect(TranscriptChunker.halves("Одно длинное предложение без единой границы внутри.") == nil)
        #expect(TranscriptChunker.halves("Да, хорошо. Отправь отчёт сегодня вечером.") == nil)
    }

    // MARK: - Термин в составном слове

    @Test(arguments: [
        ("Это короткие отхок-запросы.", "Это короткие ad hoc-запросы."),
        ("Это ад-хок-задача.", "Это ad hoc-задача."),
        ("Сделай ад хок отчёт.", "Сделай ad hoc отчёт."),
        ("Кто-то пришёл в веб-студию.", "Кто-то пришёл в веб-студию."),
    ])
    func termInsideCompoundIsReplaced(_ input: String, _ expected: String) {
        let index = DictionaryIndex(
            userEntries: [], packs: DictionaryStore.loadPacks(from: .main), disabledPacks: [], disabledPackWords: [],
            disabledPackVariants: [], checker: SpellCommonWordChecker.shared)
        #expect(index.apply(to: input, language: .ru).text == expected)
    }

    /// Термин, записанный верно, модель уже не выкинет: проверка вернёт сказанное.
    @Test func lostTermIsRejected() {
        #expect(GroundingValidator.validate(
            input: "Это всегда короткие сообщения, ad hoc-запросы.", output: "Это всегда короткие запросы.", level: .clean)
            == .rejected(reason: "Пропущен исходный термин ad"))
    }

    // MARK: - Счёт подряд

    @Test(arguments: [
        ("Раз, два, три, четыре, пять.", "Раз, два, три, четыре, пять."),
        ("Раз, два, три, четыре, пять, вышел зайчик погулять.", "Раз, два, три, четыре, пять, вышел зайчик погулять."),
        ("Проверка звука, раз два три.", "Проверка звука, раз два три."),
        ("Раз, два.", "Раз, два."),
        ("Один, два, три, начали.", "1, 2, 3, начали."),
        // Не счёт: обычные числа по-прежнему цифрами
        ("Ещё раз, два файла пропали.", "Ещё раз, 2 файла пропали."),
        ("Три, четыре, пять.", "3, 4, 5."),
        ("Два, три дня.", "2, 3 дня."),
        ("Остался один, два ушли.", "Остался один, 2 ушли."),
        ("Раз пять проверил.", "Раз 5 проверил."),
        // Граница предложения или строки обрывает ряд
        ("Он остался один. Два, три дня подождём.", "Он остался один. 2, 3 дня подождём."),
        ("Сделай ещё раз. Два, три файла.", "Сделай ещё раз. 2, 3 файла."),
        ("Он остался один\nДва, три дня подождём.", "Он остался один\n2, 3 дня подождём."),
    ])
    func countingIsWrittenOneWay(_ input: String, _ expected: String) {
        #expect(NumberNormalizer.normalize(input, keepLoneOne: true) == expected)
    }
}

/// Подмена модели, которая отвечает по тексту куска и считает вызовы.
private final class ScriptedPieceBackend: CleanupBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private let reply: @Sendable (String) -> String

    init(_ reply: @escaping @Sendable (String) -> String) { self.reply = reply }

    var calls: Int { lock.withLock { count } }

    func complete(system: String, user: String, deadlines: CleanupDeadlines) async throws -> String {
        lock.withLock { count += 1 }
        return reply(user)
    }
}

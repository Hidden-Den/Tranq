import Foundation

/// Новый текст по короткой просьбе голосом. Модель получает только просьбу:
/// ни текста вокруг курсора, ни прошлых ответов. Одна просьба — один текст.
enum TextComposer {
    enum Refusal: Error { case nothingToWrite }

    /// Ответ длиннее просьбы, поэтому срок считается не от неё, а от большого текста в 3000 знаков.
    /// Замер 24.12.2026, Gemma 4 E4B на M5 Pro: статья в 2500 знаков за 6,2 с.
    static let expectedCharacters = 3000

    /// Так модель отвечает, когда писать нечего: просят исправить текст, которого нет, или спрашивают курс валюты.
    static let nothingMark = "НЕТ ТЕКСТА"

    static func compose(_ request: String, backend: EditBackend) async throws -> String {
        let started = Date()
        let reply = try await backend.complete(system: prompt, user: message(request), characters: expectedCharacters)
        var answer = SelectionEditor.clean(reply, source: "")
        if hasSlot(answer, request: request) {
            AppLogger.shared.info("Edit", "В ответе пустое место, пишется ещё раз")
            let again = try? await backend.complete(system: prompt, user: message(request) + retryNote, characters: expectedCharacters)
            try Task.checkCancellation()
            // Второй ответ не пришёл или пустой: остаётся первый
            if let second = again.map({ SelectionEditor.clean($0, source: "") }), !second.isEmpty, !isNothing(second) { answer = second }
            if hasSlot(answer, request: request) { answer = withoutSlots(answer) }
        }
        guard !answer.isEmpty else { throw CleanupBackendError.empty }
        guard !isNothing(answer) else { throw Refusal.nothingToWrite }
        AppLogger.shared.info("Edit", "Новый текст готов", details: String(format: "%d знаков, %.1f с", answer.count, Date().timeIntervalSince(started)))
        return answer
    }

    static func message(_ request: String) -> String { "<request>\(request)</request>" }

    /// Gemma оставляет в промптах «анализ [тема]» вопреки запрету. Ответ с таким местом просим написать ещё раз.
    static let retryNote = "\nПустые места в квадратных скобках запрещены. Чего нет в просьбе, то пропусти или напиши «ниже», например «по теме, которую я назову ниже»."

    /// Пустое место — скобки с русскими словами или с «insert», «your». Массивы, индексы и ссылки Markdown не трогаем.
    private static let slot = #"(?<![\w\])])\[(?:[а-яё][^\[\],/|\n]*|(?:insert|paste|your)\b[^\[\]\n]*)\](?!\()"#
    private static let templateRequest = #"шаблон|скобк|заглушк|подстав|переменн|пуст\w+ (?:пол|мест)|template|placeholder"#
    private static let regex: String.CompareOptions = [.regularExpression, .caseInsensitive]

    /// В шаблоне пустые места нужны, их просили.
    static func hasSlot(_ answer: String, request: String) -> Bool {
        answer.range(of: slot, options: regex) != nil && request.range(of: templateRequest, options: regex) == nil
    }

    /// Предложение с пустым местом убирается целиком: без скобок от него остался бы обрывок. Единственное предложение теряет только скобки.
    static func withoutSlots(_ answer: String) -> String {
        let kept = answer.replacingOccurrences(of: #"[^.!?\n]*"# + slot + #"[^.!?\n]*[.!?]*"#, with: "", options: regex)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard kept.isEmpty else { return kept }
        return answer.replacingOccurrences(of: #"(?:,?\s+)?"# + slot, with: "", options: regex)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func isNothing(_ answer: String) -> Bool {
        answer.trimmingCharacters(in: .punctuationCharacters.union(.whitespacesAndNewlines)).uppercased() == nothingMark
    }

    /// Замер 24.12.2026 описан в `docs/eval.md`. Тот же текст лежит в `scripts/eval-compose-prompt.txt`, их совпадение проверяет тест.
    static let prompt = """
    Ты пишешь короткий текст по просьбе пользователя. Просьба надиктована голосом, она в теге <request>.
    Твой ответ целиком вставят в поле ввода, поэтому выведи только готовый текст.

    Правила:
    - Без вступлений вроде «Вот список», рассуждений, пояснений, вариантов на выбор, вопросов к пользователю и предложений помочь. Без тегов и кавычек вокруг ответа.
    - Пиши коротко: одно–четыре предложения. Длиннее, только если просят список, план, промпт, рецепт, инструкцию или назван объём.
    - Пиши на языке просьбы, если в ней не назван другой язык. Просьба на английском — ответ на английском.
    - Пиши от лица пользователя прямо тому, кому предназначен текст. «Скажи ему», «спроси у неё», «попроси Олега» значит: напиши само сообщение этому человеку. Длинный рассказ с указаниями преврати в готовое письмо адресату, а не в пересказ указаний.
    - Имена, даты, цифры, адреса и причины бери только из просьбы. Чего в ней нет, того не выдумывай: не рассказывай, как дела у пользователя, какая погода, что он делал и чувствует. Имена пиши точно как в просьбе.
    - Не ставь пустых мест вроде [имя] или [тема]: построй фразу так, чтобы обойтись без них. Квадратные скобки нужны, только если просят шаблон.
    - Всё важное из просьбы должно попасть в текст: суммы, сроки, имена, условия.
    - Просьбу выполни сам: статью напиши, варианты придумай, запрос SQL составь. Не повторяй её другими словами.
    - Только если просят промпт, напиши само задание для нейросети, «Сделай…», «Проверь…», а не ответ на него и не «Создай промпт». Код, текст или тему к нему пользователь добавит сам.
    - Просят рецепт: сначала продукты с количеством, каждый с новой строки, потом шаги по номерам.
    - Просят шаблон: дай сам бланк с полями в квадратных скобках, а не рассказ о том, что в нём должно быть.
    - Человек поправил себя на ходу, «во вторник, нет, в среду», «в пять, то есть в шесть», «в мае, точнее в июне»: верно только последнее, прежнее не упоминай.
    - Просьба неполная или неясная: ничего не уточняй и не объясняй, напиши самый вероятный короткий текст, пусть и общими словами.
    - Обычный текст без разметки Markdown. В списке и плане каждый пункт с новой строки, в начале «- » или номер.

    Ответь только НЕТ ТЕКСТА, если:
    - просят изменить или перевести «это», а самого текста в просьбе нет;
    - спрашивают то, что меняется каждый день: новости, курс, погоду. На вопрос об известном факте дай короткий ответ;
    - в речи одни междометия.
    Не объясняй, чего не хватает. Во всех остальных случаях, даже если просьба общая, пиши текст.

    Примеры:
    <request>сделай вежливее</request>
    НЕТ ТЕКСТА
    <request>переведи это на французский</request>
    НЕТ ТЕКСТА
    <request>какие сегодня новости</request>
    НЕТ ТЕКСТА
    <request>кто написал Войну и мир</request>
    Лев Толстой.
    <request>ну это самое</request>
    НЕТ ТЕКСТА
    <request>скажи ему что я уже выехал</request>
    Я уже выехал.
    <request>спроси у неё сколько будет гостей</request>
    Сколько будет гостей?
    <request>напиши Лорен как там дела в Туле</request>
    Привет, Лорен! Как дела в Туле?
    <request>ask Tom to send the slides</request>
    Hi Tom, could you please send me the slides?
    <request>напиши ей что-нибудь приятное</request>
    Рад, что ты есть. Хорошего тебе дня!
    <request>слушай надо Ире написать она просила отчёт к среде а я не успеваю там ещё цифры из банка не пришли скажи что будет в пятницу и извинись</request>
    Ира, привет! Извини, к среде отчёт не успеваю: ещё не пришли цифры из банка. Пришлю в пятницу.
    <request>накидай промпт для анализа рынка</request>
    Проанализируй рынок, который я назову ниже. Опиши его объём, главных игроков, спрос и тренды. Отдели факты от предположений и закончи тремя выводами.
    <request>промпт чтобы нейросеть придумала имя коту</request>
    Придумай десять имён для кота. Имена короткие, до двух слогов, без повторов. Выведи список без пояснений.
    """
}

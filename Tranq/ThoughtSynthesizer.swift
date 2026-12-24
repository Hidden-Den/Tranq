import Foundation

public final class ThoughtSynthesizer {
    public static let shared = ThoughtSynthesizer()

    private init() {}

    /// Детерминированный первый этап: паразиты, заикания, абзацы и числа цифрами.
    /// Всегда даёт читаемый текст и служит запасным результатом при любой проблеме модели.
    static func stageOne(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefiltered = DisfluencyPrefilter.filter(trimmed)
        let formatted = TextFormatter.formatIntoParagraphs(prefiltered)
        return NumberNormalizer.normalize(formatted, keepLoneOne: true)
    }

    /// Очистка речи до заданного уровня. Любая проблема с моделью даёт текст первого этапа
    /// и причину в `fallback`.
    /// - Parameters:
    ///   - backend: исполнитель; `nil` выбирает по настройке движка
    ///   - telemetry: хранилище замеров; `nil` берёт общее, подмена нужна тестам
    ///   - noteId: заметка, для которой идёт очистка; при замке попадает в лог вместо текста
    func clean(
        _ text: String,
        level: CleanupLevel,
        targetBundleId: String?,
        firedSpellings: [String],
        language: DictionaryLanguage,
        backend: CleanupBackend? = nil,
        telemetry: CleanupTelemetry? = nil,
        noteId: UUID? = nil
    ) async -> CleanupResult {
        let stageOne = Self.stageOne(text)
        // Речь из одних звуков: модель не нужна, а текст не от неё
        guard !stageOne.isEmpty else { return CleanupResult(text: "", fallback: .shortPhrase) }

        if level == .verbatim {
            return CleanupResult(text: stageOne, fallback: nil)
        }

        // Фразы до 3 слов не требуют модели
        let wordCount = stageOne.split(whereSeparator: { $0.isWhitespace }).count
        if wordCount <= 3 {
            AppLogger.shared.info("Pipeline", "Этап 2 пропущен: короткая фраза (\(wordCount) сл.)", details: "Отдан текст: \(AppLogger.shared.transcript(stageOne, id: noteId))")
            return CleanupResult(text: stageOne, fallback: .shortPhrase)
        }

        let settings = VoiceIntelligenceSettings.shared
        let resolvedBackend: CleanupBackend
        let modelName: String
        // Сроки считаются на кусок, а не на всю речь: у каждого куска свой размер
        let deadlinesFor: (_ characters: Int, _ parallel: Int) -> CleanupDeadlines
        if let backend {
            resolvedBackend = backend
            modelName = String(describing: type(of: backend))
            deadlinesFor = { characters, _ in CleanupDeadlines.external(characters: characters, setting: settings.adaptiveTimeoutSeconds) }
        } else {
            switch settings.engine {
            case .airGapped:
                let slmModel = SLMModelStore.shared.model(named: settings.localModel)
                guard let slmModel, SLMModelStore.shared.isModelDownloaded(slmModel) else {
                    AppLogger.shared.warn(
                        "Pipeline", "Этап 2: локальная модель не скачана",
                        details: "Скачайте модель в настройках или выберите внешний движок. Отдан текст распознавателя."
                    )
                    return CleanupResult(text: stageOne, fallback: .notConfigured)
                }
                guard HardwareWatchdog.evaluateInferenceSafety() == .allowed else {
                    AppLogger.shared.warn("Pipeline", "Этап 2: пропуск по условиям безопасности оборудования")
                    return CleanupResult(text: stageOne, fallback: .hardware)
                }
                resolvedBackend = LocalBackend(modelPath: SLMModelStore.shared.localFileURL(for: slmModel).path)
                modelName = settings.localModel
                deadlinesFor = { CleanupDeadlines.local(setting: settings.adaptiveTimeoutSeconds, parallel: $1) }

            case .external:
                guard AIProviderStore.shared.isConfigured else {
                    AppLogger.shared.warn(
                        "Pipeline", "Этап 2: внешний провайдер не настроен",
                        details: "Заполните ключ, адрес и модель в разделе ИИ-провайдер. Отдан текст распознавателя."
                    )
                    return CleanupResult(text: stageOne, fallback: .notConfigured)
                }
                resolvedBackend = ExternalBackend(config: AIProviderStore.shared.config, telemetry: telemetry)
                modelName = AIProviderStore.shared.config.model
                deadlinesFor = { characters, _ in CleanupDeadlines.external(characters: characters, setting: settings.adaptiveTimeoutSeconds) }
            }
        }

        let store: CleanupTelemetry
        if let telemetry { store = telemetry } else { store = await CleanupTelemetry.shared }
        let pieces = TranscriptChunker.chunks(stageOne)
        let parallel = min(max(1, resolvedBackend.maxParallelPieces), pieces.count)
        let piece = { (piece: String) async -> CleanupResult in
            await self.cleanPiece(
                piece, level: level, firedSpellings: firedSpellings, language: language,
                backend: resolvedBackend, modelName: modelName, deadlines: deadlinesFor(piece.count, parallel),
                store: store, noteId: noteId
            )
        }

        guard pieces.count > 1 else { return await piece(stageOne) }

        AppLogger.shared.info("Pipeline", "Этап 2: длинная речь, кусков: \(pieces.count)", details: "\(stageOne.count) симв., одновременно \(parallel)")
        let results = await Self.mapInOrder(pieces, limit: parallel, piece)

        let cleaned = results.filter { $0.fallback == nil }.count
        // Не прошёл ни один кусок: всё как при одном запросе, текст этапа 1 и первая причина
        guard cleaned > 0 else { return CleanupResult(text: stageOne, fallback: results.first?.fallback) }
        if cleaned < results.count {
            AppLogger.shared.warn("Pipeline", "Этап 2: очищено кусков \(cleaned) из \(results.count)", details: "Остальные вставлены как сказаны")
        }
        return CleanupResult(text: results.map(\.text).joined(separator: "\n\n"), fallback: nil)
    }

    /// Обрабатывает куски одновременно, не больше `limit` сразу. Ответы стоят в порядке кусков,
    /// в каком бы порядке они ни пришли.
    static func mapInOrder<Output>(_ pieces: [String], limit: Int, _ work: @escaping (String) async -> Output) async -> [Output] {
        await withTaskGroup(of: (Int, Output).self) { group in
            var results = [Output?](repeating: nil, count: pieces.count)
            var next = 0
            func launch() {
                guard next < pieces.count else { return }
                let index = next
                next += 1
                group.addTask { (index, await work(pieces[index])) }
            }
            for _ in 0..<max(1, limit) { launch() }
            while let (index, output) = await group.next() {
                results[index] = output
                launch()
            }
            return results.compactMap { $0 }
        }
    }

    /// Абзацы ответа модели. Модель склеивает абзацы куска в один: замер 09.12.2026 на 302 кусках
    /// диктовок, из 45 разрывов осталось 5. Просьба в промпте их сохраняла, но модель хуже
    /// убирала паразитов, поэтому абзацы ставятся заново тем же правилом, что на этапе 1.
    /// Ответ со своими переводами строк, например список или тон правила, не трогается.
    static func restoringParagraphs(_ output: String, input: String) -> String {
        guard input.contains("\n\n"), !output.contains("\n") else { return output }
        return TextFormatter.formatIntoParagraphs(output)
    }

    /// Возвращает ответ «Да,», «Нет,» или отказ «Не надо,» в начало речи. Промпт велит убирать пустое «да», и Gemma
    /// снимает его и там, где это ответ собеседнику: в диктовках декабря 2026 «Да, могли» стало «Могли».
    /// Правка только для случая, когда остальное начало на месте: ответ модели начинается
    /// с того же слова, что шло в речи после «Да,».
    static func restoringAnswer(_ output: String, input: String) -> String {
        for pattern in answerPatterns {
            guard let answer = input.range(of: pattern, options: .regularExpression) else { continue }
            let next = input[answer.upperBound...].prefix { $0.isLetter || $0.isNumber }
            let first = output.prefix { $0.isLetter || $0.isNumber }
            guard !next.isEmpty, next.lowercased() == first.lowercased(),
                  // «Да, нет, не нужно»: говорящий поправил сам ответ, отменённый не возвращается
                  !["да", "нет", "не"].contains(next.lowercased()) else { continue }
            // Регистр слова берётся из речи: «да, Waves», но «да, давайте»
            return String(input[answer]) + next + output.dropFirst(first.count)
        }
        return output
    }

    /// Ответы в начале речи, от длинного к короткому. Отказ «Не, не надо, я просто уточнил»
    /// модель выкидывала целиком, и от него оставалось «Я просто уточнил».
    private static let answerPatterns = [
        #"^(?:(?:Не|Нет|Да нет), не|Не) (?:надо|нужно|стоит)[,.] "#,
        #"^(?:Да нет|Да|Нет|Не), "#,
    ]

    /// Всё, что делается с ответом модели после валидатора. Замер идёт этим же путём.
    static func finishing(_ validated: String, input: String, level: CleanupLevel) -> String {
        let restored = MeaningRestorer.restore(restoringAnswer(validated, input: input), input: input, level: level)
        return restoringParagraphs(restored, input: input)
    }

    /// Очистка одного куска речи одним запросом. Любая проблема даёт сам кусок и причину:
    /// отказ по куску стоит одного абзаца, а не всей диктовки.
    private func cleanPiece(
        _ stageOne: String,
        level: CleanupLevel,
        firedSpellings: [String],
        language: DictionaryLanguage,
        backend resolvedBackend: CleanupBackend,
        modelName: String,
        deadlines: CleanupDeadlines,
        store: CleanupTelemetry,
        noteId: UUID?
    ) async -> CleanupResult {
        let request = { (piece: String) async -> CleanupResult in
            // Свой номер попытки: куски идут одновременно, и замеры не должны перемешаться
            await TelemetryAttempt.$id.withValue(UUID()) {
                await self.requestPiece(
                    piece, level: level, firedSpellings: firedSpellings, language: language,
                    backend: resolvedBackend, modelName: modelName, deadlines: deadlines, store: store, noteId: noteId
                )
            }
        }
        let started = CFAbsoluteTimeGetCurrent()
        let whole = await request(stageOne)
        // Одна потерянная цифра оставляла неочищенной всю короткую диктовку. Половины проверяются
        // порознь, и как сказана вставляется только та, где потеря. Второй заход один
        guard case .rejected = whole.fallback, level == .clean,
              CFAbsoluteTimeGetCurrent() - started < Self.maxSecondsBeforeHalves,
              let halves = TranscriptChunker.halves(stageOne) else { return whole }
        let results = await Self.mapInOrder(
            [halves.first, halves.second], limit: min(2, max(1, resolvedBackend.maxParallelPieces)), request)
        guard results.contains(where: { $0.fallback == nil }) else { return whole }
        AppLogger.shared.info("Pipeline", "Этап 2: отклонённый кусок очищен по половинам",
                              details: "принято \(results.filter { $0.fallback == nil }.count) из 2")
        return CleanupResult(text: results.map(\.text).joined(separator: halves.gap), fallback: nil)
    }

    /// Дольше этого первый ответ ждали и так: второй заход задержал бы вставку ещё сильнее.
    static let maxSecondsBeforeHalves = 3.0

    private func requestPiece(
        _ stageOne: String,
        level: CleanupLevel,
        firedSpellings: [String],
        language: DictionaryLanguage,
        backend resolvedBackend: CleanupBackend,
        modelName: String,
        deadlines: CleanupDeadlines,
        store: CleanupTelemetry,
        noteId: UUID?
    ) async -> CleanupResult {
        var system = Self.getSystemPrompt(for: level)
        let dictionaryHint = DictionaryStore.shared.promptHint(firedSpellings: firedSpellings, language: language)
        if !dictionaryHint.isEmpty { system += "\n\n" + dictionaryHint }
        let suspects = DictionaryStore.shared.index?.termSuspects(in: stageOne, language: language) ?? []
        let termHint = DictionaryStore.shared.termHint(suspects)
        if !termHint.isEmpty {
            system += "\n\n" + termHint
            // Подсказка собрана из слов диктовки: при замке пишется только число слов
            AppLogger.shared.info("Pipeline", "Этап 2: подсказка терминов",
                                  details: AppLogger.shared.redactTranscripts ? "слов: \(suspects.count)" : termHint)
        }

        let attemptStarted = CFAbsoluteTimeGetCurrent()
        await store.begin(model: modelName)

        let reply: String
        do {
            reply = try await resolvedBackend.complete(system: system, user: stageOne, deadlines: deadlines)
            await store.finish(outcome: .success, totalSeconds: CFAbsoluteTimeGetCurrent() - attemptStarted)
        } catch let error as CleanupBackendError {
            await store.finish(outcome: error == .timeout ? .timeout : .error, totalSeconds: CFAbsoluteTimeGetCurrent() - attemptStarted)
            let reason: FallbackReason
            switch error {
            case .timeout: reason = .timeout
            case .empty: reason = .emptyResponse
            case .http(let code): reason = .providerError(code)
            case .unavailable, .connectionLost: reason = .providerUnavailable
            // Неполный текст не результат: кусок вставляется как сказан, а причина видна в журнале
            case .truncated: reason = .rejected("Ответ модели обрезан по лимиту длины")
            }
            AppLogger.shared.warn("Pipeline", "Этап 2: модель не дала ответ, \(error.logDescription)", details: "Откат на текст этапа 1")
            return CleanupResult(text: stageOne, fallback: reason)
        } catch {
            await store.finish(outcome: .error, totalSeconds: CFAbsoluteTimeGetCurrent() - attemptStarted)
            AppLogger.shared.warn("Pipeline", "Этап 2: ошибка модели \(error.localizedDescription)", details: "Откат на текст этапа 1")
            return CleanupResult(text: stageOne, fallback: .providerUnavailable)
        }

        let cleaned = Self.stripThinkingTags(from: reply)
        guard !cleaned.isEmpty else {
            return CleanupResult(text: stageOne, fallback: .emptyResponse)
        }

        let customTerms = DictionaryStore.shared.index?.approvedSpellings ?? []
        switch GroundingValidator.validate(input: stageOne, output: cleaned, level: level, customTerms: customTerms, termSuspects: suspects) {
        case .valid(let validated):
            let text = Self.finishing(validated, input: stageOne, level: level)
            AppLogger.shared.info("Pipeline", "Этап 2 завершён: модель очистила речь", details: "Итог: \(AppLogger.shared.transcript(text, id: noteId))")
            return CleanupResult(text: text, fallback: nil)
        case .rejected(let reason):
            // Причина может назвать слово или число из диктовки, при замке она скрыта
            let shown = AppLogger.shared.redactTranscripts ? "причина скрыта" : reason
            AppLogger.shared.warn("Pipeline", "Этап 2: валидатор отклонил результат, \(shown)", details: "Откат на текст этапа 1")
            return CleanupResult(text: stageOne, fallback: .rejected(reason))
        }
    }

    /// Что греть перед диктовкой.
    public enum PrewarmPlan: Equatable {
        case nothing
        case localModel(path: String)
    }

    /// Решение о прогреве. Внешний провайдер не греется: на стороне API греть нечего,
    /// а сокет, открытый на старте записи, шлюз закрывает, пока человек говорит, и запрос
    /// получает мёртвое соединение из пула. Рукопожатие TLS стоит 0,15 с, потеря очистки дороже.
    static func prewarmPlan(engine: VoiceEngine, downloadedModelPath: String?) -> PrewarmPlan {
        switch engine {
        case .external:
            return .nothing
        case .airGapped:
            // Греется только выбранная и скачанная модель, как в `clean`: чужая заняла бы гигабайты памяти зря
            guard let path = downloadedModelPath else { return .nothing }
            return .localModel(path: path)
        }
    }

    /// Предварительный прогрев локальной модели во время диктовки
    public func prewarmConnection(for engine: VoiceEngine) {
        var downloaded: String?
        if let model = SLMModelStore.shared.model(named: VoiceIntelligenceSettings.shared.localModel),
           SLMModelStore.shared.isModelDownloaded(model) {
            downloaded = SLMModelStore.shared.localFileURL(for: model).path
        }
        switch Self.prewarmPlan(engine: engine, downloadedModelPath: downloaded) {
        case .nothing:
            return
        case .localModel(let path):
            LocalSynthServiceClient.shared.prewarm(modelPath: path)
        }
    }

    // MARK: - Промпты по уровням

    /// Как писать термины, общее для всех уровней с моделью.
    /// Замер 25.11.2026: правило про русские окончания модель применяла и к названиям,
    /// «на Нетфликсе» и «в Фигме» оставались кириллицей. Названия теперь отдельным правилом.
    static let termsRule = "Латинские термины и аббревиатуры пиши латиницей: CRM, B2B, staging, pull request. Названия программ, сервисов, брендов, игр, фильмов и сериалов пиши как в оригинале, даже если в речи они звучат по-русски или с русским окончанием: в Фигме → в Figma, на Нетфликсе → на Netflix, Клод → Claude, Лига Легенд → League of Legends. Русские названия и аббревиатуры пиши кириллицей: Яндекс Музыка, БТИ, НДС. Жаргонные слова с русскими окончаниями оставляй кириллицей: задеплоить, митинг, фича."

    /// Речь говорящего передаётся как есть, мат в том числе. Тон правила может это переопределить.
    static let profanityRule = "Мат и грубые слова говорящего оставь как сказано: не смягчай, не маскируй звёздочками и не заменяй."

    /// Тон меняет слова, а не состав речи и не лицо. Замер делового тона 20.11.2026 на 68 диктовках:
    /// haiku выбрасывала резкие фразы целиком, обезличивала «я заказал» в «заказ был оформлен»
    /// и превращала поручение в безличное «Ольге нужно подготовить договор».
    static let rewriteKeepsThoughtsRule = "Сохрани каждую мысль говорящего, её намерение и лицо: кто говорит и к кому обращается, «я», «мы» и «мне» остаются. Ни одной мысли не выбрасывай и ничего не добавляй от себя. Поручение другому человеку оставь поручением: «скажи Игорю, чтобы прислал счёт» не превращай ни в письмо Игорю, ни в безличное «Игорю нужно прислать счёт»."

    public static func getSystemPrompt(for level: CleanupLevel) -> String {
        let base: String
        // Тон правила может сам решить судьбу мата: тогда общее правило не добавляется.
        var keepsProfanity = true
        switch level {
        case .verbatim, .clean:
            let custom = VoiceIntelligenceSettings.shared.customSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
            base = custom.isEmpty ? VoiceIntelligenceSettings.defaultCustomPrompt : custom

        case .rewrite(let tone):
            // Тон переписывает речь по задаче: запрет пересказа и пример буквальной очистки ему противоречат
            base = VoiceIntelligenceSettings.defaultCustomPrompt
                .replacingOccurrences(
                    of: VoiceIntelligenceSettings.keepWordsRule,
                    with: "4. Перепиши в тоне: \(tone). \(rewriteKeepsThoughtsRule) Структурируй по абзацам, если текст длинный."
                )
                .replacingOccurrences(of: "\n" + VoiceIntelligenceSettings.noRetellRule, with: "")
                .replacingOccurrences(of: "\n\n" + VoiceIntelligenceSettings.addressedExample, with: "")
            keepsProfanity = !tone.contains(RuleTone.dropProfanity) && !tone.contains(RuleTone.keepProfanity)
        }
        let tail = keepsProfanity ? termsRule + "\n" + profanityRule : termsRule
        return base + "\n\n" + tail
    }

    /// Удаление блоков размышлений <think>...</think>
    public static func stripThinkingTags(from text: String) -> String {
        let pattern = #"(?s)<think>.*?</think>"#
        var cleaned = text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        // Если тег остался незакрытым
        if let range = cleaned.range(of: "<think>") {
            cleaned = String(cleaned[..<range.lowerBound])
        }
        return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

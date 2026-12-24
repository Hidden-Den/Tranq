import Testing
import Foundation
@testable import Tranq

/// Замер очистки по кускам на настоящих диктовках: внешний провайдер или локальная модель.
///
/// Каждый кусок проходит тот же путь, что в приложении: этап 1, нарезка, подсказка
/// терминов из встроенных наборов, потоковый запрос и валидатор. В отчёт идёт решение
/// валидатора с причиной, чтобы видеть, что именно отклоняется и почему.
///
/// Пропускается, пока не задано окружение. Диктовки и ключ в репозиторий не попадают:
///   TRANQ_PIECE_EVAL_CASES  путь к JSON-массиву сырых расшифровок
///   TRANQ_PIECE_EVAL_OUT    путь к отчёту JSON
///   TRANQ_PIECE_EVAL_BASE, TRANQ_PIECE_EVAL_MODEL, TRANQ_PIECE_EVAL_KEY  провайдер
///   TRANQ_PIECE_EVAL_LOCAL_MODEL вместо провайдера: путь к .gguf, свой llama-server
///   TRANQ_PIECE_EVAL_TIMEOUT    срок локальной модели на кусок, по умолчанию боевые 6 с
///   TRANQ_PIECE_EVAL_MAX_TOKENS лимит ответа локальной модели вместо боевого: проверка обрыва
///   TRANQ_PIECE_EVAL_TONE       business или casual: уровень с тоном правила вместо чистой мысли
///   TRANQ_PIECE_EVAL_DICTIONARY=1 замены словаря до модели и после, как в приложении
///   TRANQ_PIECE_EVAL_PROMPT необязательно: файл с системным промптом вместо боевого
///   TRANQ_PIECE_EVAL_REPLAY необязательно: прежний отчёт; модель не зовётся, его ответы
///                           заново проходят валидатор. Так правка валидатора сравнивается
///                           на тех же самых текстах
///   TRANQ_PIECE_EVAL_LONG=1 вместо кусков меряет длинные диктовки целиком: по очереди и одновременно
/// Запуск: scripts/eval-external.sh
struct PieceEvalTests {
    struct Row: Codable {
        let caseIndex: Int
        let pieceIndex: Int
        let input: String
        let output: String?
        let verdict: String
        let reason: String?
        /// Время ответа модели на кусок; нет в отчётах до 20.11.2026 и при повторе.
        var seconds: Double?
        /// Что вставлено после второго захода по половинам, если первый ответ отклонён.
        var halves: String? = nil
    }

    /// Уровень замера: тон правила из окружения или чистая мысль.
    static func level(_ env: [String: String]) -> CleanupLevel {
        switch env["TRANQ_PIECE_EVAL_TONE"] {
        case "business": return .rewrite(tone: RuleTone.business.instruction)
        case "casual": return .rewrite(tone: RuleTone.casual.instruction)
        default: return .clean
        }
    }

    @Test(.timeLimit(.minutes(30))) func liveExternalPieces() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["TRANQ_PIECE_EVAL_LONG"] != "1" else { return }
        let level = Self.level(env)
        if let replayPath = env["TRANQ_PIECE_EVAL_REPLAY"], let outPath = env["TRANQ_PIECE_EVAL_OUT"] {
            try replay(from: replayPath, to: outPath, level: Self.level(env))
            return
        }
        guard let casesPath = env["TRANQ_PIECE_EVAL_CASES"], let outPath = env["TRANQ_PIECE_EVAL_OUT"] else { return }

        let spoken = try JSONDecoder().decode([String].self, from: Data(contentsOf: URL(fileURLWithPath: casesPath)))
        let system: String
        if let promptPath = env["TRANQ_PIECE_EVAL_PROMPT"] {
            system = try String(contentsOfFile: promptPath, encoding: .utf8)
        } else {
            system = ThoughtSynthesizer.getSystemPrompt(for: level)
        }
        let store = DictionaryStore.shared
        // Индекс собирается в фоне: без ожидания замер шёл бы без словаря, строже приложения
        store.waitForIndex()
        #expect(store.index != nil)
        let customTerms = store.index?.approvedSpellings ?? []
        let backend: CleanupBackend
        let deadlinesFor: (Int) -> CleanupDeadlines
        // Локальный сервер отвечает по одному: параллельные куски ждали бы в очереди за счёт своего срока
        let parallel: Int
        if let modelPath = env["TRANQ_PIECE_EVAL_LOCAL_MODEL"], !modelPath.isEmpty {
            try #require(LocalLLMServer.isAvailable, "в бандле нет llama-server")
            LocalLLMServer.shared.prewarm(modelPath: modelPath)
            let ready = Date().addingTimeInterval(180)
            while !LocalLLMServer.shared.isReady(for: modelPath) {
                try #require(Date() < ready, "llama-server не загрузил модель за 180 с")
                try await Task.sleep(nanoseconds: 500_000_000)
            }
            if let limit = Int(env["TRANQ_PIECE_EVAL_MAX_TOKENS"] ?? "") { LocalLLMServer.maxTokens = limit }
            backend = LocalBackend(modelPath: modelPath)
            let setting = Double(env["TRANQ_PIECE_EVAL_TIMEOUT"] ?? "") ?? 6
            deadlinesFor = { _ in CleanupDeadlines.local(setting: setting) }
            parallel = 1
        } else {
            guard let base = env["TRANQ_PIECE_EVAL_BASE"], let model = env["TRANQ_PIECE_EVAL_MODEL"],
                  let key = env["TRANQ_PIECE_EVAL_KEY"] else { return }
            backend = ExternalBackend(
                config: AIProviderConfig(baseURL: base, apiKey: key, model: model, providerID: "openrouter"),
                telemetry: await CleanupTelemetry(storeURL: FileManager.default.temporaryDirectory
                    .appendingPathComponent("piece-eval-\(UUID().uuidString).json"))
            )
            deadlinesFor = { CleanupDeadlines.external(characters: $0, setting: 6) }
            parallel = 4
        }

        // Словарь в приложении меняет варианты на написания до модели и ещё раз после неё
        let useDictionary = env["TRANQ_PIECE_EVAL_DICTIONARY"] == "1"
        let dictionary = { (text: String) -> String in
            useDictionary ? (store.index?.apply(to: text, language: .ru).text ?? text) : text
        }

        // Куски всех диктовок; короткие фразы до трёх слов модель в приложении не видит
        var jobs: [(caseIndex: Int, pieceIndex: Int, piece: String)] = []
        for (caseIndex, raw) in spoken.enumerated() {
            let stageOne = ThoughtSynthesizer.stageOne(dictionary(raw))
            guard stageOne.split(whereSeparator: \.isWhitespace).count > 3 else { continue }
            for (pieceIndex, piece) in TranscriptChunker.chunks(stageOne).enumerated() {
                jobs.append((caseIndex, pieceIndex, piece))
            }
        }

        // Один запрос по куску: модель, валидатор и правки ответа, как в приложении
        let attempt = { (piece: String) async throws -> (result: ValidationResult, reply: String) in
            let suspects = store.index?.termSuspects(in: piece, language: .ru) ?? []
            let hint = store.termHint(suspects)
            let prompt = hint.isEmpty ? system : system + "\n\n" + hint
            let reply = ThoughtSynthesizer.stripThinkingTags(
                from: try await backend.complete(system: prompt, user: piece, deadlines: deadlinesFor(piece.count)))
            let result = GroundingValidator.validate(input: piece, output: reply, level: level,
                                                     customTerms: customTerms, termSuspects: suspects)
            guard case .valid(let text) = result else { return (result, reply) }
            return (.valid(sanitizedText: dictionary(ThoughtSynthesizer.finishing(text, input: piece, level: level))), reply)
        }

        let rows = try await withThrowingTaskGroup(of: Row.self) { group in
            var rows: [Row] = []
            var next = 0
            func launch() {
                guard next < jobs.count else { return }
                let job = jobs[next]
                next += 1
                group.addTask {
                    let started = Date()
                    do {
                        let (result, reply) = try await attempt(job.piece)
                        let seconds = Date().timeIntervalSince(started)
                        switch result {
                        case .valid(let text):
                            return Row(caseIndex: job.caseIndex, pieceIndex: job.pieceIndex, input: job.piece,
                                       output: text, verdict: "valid", reason: nil, seconds: seconds)
                        case .rejected(let reason):
                            // Приложение чистит отклонённый кусок по половинам: вердикт остаётся за первым
                            // заходом, чтобы замеры сравнивались, а вставленный текст пишется рядом
                            var inserted: String?
                            if level == .clean, let halves = TranscriptChunker.halves(job.piece) {
                                var texts: [String] = [], accepted = 0
                                for half in [halves.first, halves.second] {
                                    if case .valid(let text) = try await attempt(half).result {
                                        texts.append(text); accepted += 1
                                    } else {
                                        texts.append(half)
                                    }
                                }
                                if accepted > 0 { inserted = texts.joined(separator: halves.gap) }
                            }
                            return Row(caseIndex: job.caseIndex, pieceIndex: job.pieceIndex, input: job.piece,
                                       output: reply, verdict: "rejected", reason: reason, seconds: seconds, halves: inserted)
                        }
                    } catch {
                        return Row(caseIndex: job.caseIndex, pieceIndex: job.pieceIndex, input: job.piece,
                                   output: nil, verdict: "failed", reason: "\(error)",
                                   seconds: Date().timeIntervalSince(started))
                    }
                }
            }
            for _ in 0..<parallel { launch() }
            while let row = try await group.next() {
                rows.append(row)
                launch()
            }
            return rows.sorted { ($0.caseIndex, $0.pieceIndex) < ($1.caseIndex, $1.pieceIndex) }
        }

        try write(rows, to: outPath)
    }

    struct LongRow: Codable {
        let caseIndex: Int
        let characters: Int
        let pieces: Int
        let parallel: Int
        let sequentialSeconds: Double
        let parallelSeconds: Double
        /// Тексты совпали. У внешней модели ответы от запроса к запросу немного разные.
        let sameText: Bool
        let sameParagraphs: Bool
        let failedPieces: Int
    }

    /// Тот же исполнитель, но с заданным числом одновременных кусков.
    private struct Limited: CleanupBackend {
        let inner: CleanupBackend
        let maxParallelPieces: Int
        func complete(system: String, user: String, deadlines: CleanupDeadlines) async throws -> String {
            try await inner.complete(system: system, user: user, deadlines: deadlines)
        }
    }

    /// Время всей очистки длинной диктовки боевым путём, до и после одновременных кусков.
    @Test(.timeLimit(.minutes(10))) func longDictations() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["TRANQ_PIECE_EVAL_LONG"] == "1", let casesPath = env["TRANQ_PIECE_EVAL_CASES"],
              let outPath = env["TRANQ_PIECE_EVAL_OUT"] else { return }
        let backend: CleanupBackend
        if let modelPath = env["TRANQ_PIECE_EVAL_LOCAL_MODEL"], !modelPath.isEmpty {
            backend = LocalBackend(modelPath: modelPath)
            try #require(await LocalLLMServer.shared.waitUntilReady(for: modelPath, timeout: 60))
        } else {
            guard let base = env["TRANQ_PIECE_EVAL_BASE"], let model = env["TRANQ_PIECE_EVAL_MODEL"],
                  let key = env["TRANQ_PIECE_EVAL_KEY"], !key.isEmpty else { return }
            backend = ExternalBackend(config: AIProviderConfig(baseURL: base, apiKey: key, model: model, providerID: "openrouter"))
        }
        let spoken = try JSONDecoder().decode([String].self, from: Data(contentsOf: URL(fileURLWithPath: casesPath)))
        let store = await CleanupTelemetry(storeURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("long-eval-\(UUID().uuidString).json"))
        let run = { (text: String, parallel: Int) async -> (String, Double) in
            let started = Date()
            let result = await ThoughtSynthesizer.shared.clean(
                text, level: Self.level(env), targetBundleId: nil, firedSpellings: [], language: .ru,
                backend: Limited(inner: backend, maxParallelPieces: parallel), telemetry: store)
            return (result.text, Date().timeIntervalSince(started))
        }
        _ = await run("Ну короче давай перенесём встречу на четверг", 1)
        var rows: [LongRow] = []
        for (index, text) in spoken.enumerated() {
            let pieces = TranscriptChunker.chunks(ThoughtSynthesizer.stageOne(text)).count
            let parallel = min(backend.maxParallelPieces, pieces)
            let failuresBefore = await store.records.filter { $0.outcome != .success }.count
            let before = await run(text, 1)
            let after = await run(text, parallel)
            let paragraphs = { (text: String) in text.components(separatedBy: "\n\n").count }
            rows.append(LongRow(
                caseIndex: index, characters: text.count, pieces: pieces, parallel: parallel,
                sequentialSeconds: before.1, parallelSeconds: after.1, sameText: before.0 == after.0,
                sameParagraphs: paragraphs(before.0) == paragraphs(after.0),
                failedPieces: await store.records.filter { $0.outcome != .success }.count - failuresBefore))
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        try encoder.encode(rows).write(to: URL(fileURLWithPath: outPath))
    }

    /// Прежние ответы модели заново через валидатор, без запросов.
    private func replay(from replayPath: String, to outPath: String, level: CleanupLevel) throws {
        let store = DictionaryStore.shared
        store.waitForIndex()
        let customTerms = store.index?.approvedSpellings ?? []
        let previous = try JSONDecoder().decode([Row].self, from: Data(contentsOf: URL(fileURLWithPath: replayPath)))
        let rows = previous.map { row -> Row in
            guard let output = row.output, row.verdict != "failed" else { return row }
            let suspects = store.index?.termSuspects(in: row.input, language: .ru) ?? []
            switch GroundingValidator.validate(input: row.input, output: output, level: level,
                                               customTerms: customTerms, termSuspects: suspects) {
            case .valid(let text):
                return Row(caseIndex: row.caseIndex, pieceIndex: row.pieceIndex, input: row.input,
                           output: ThoughtSynthesizer.finishing(text, input: row.input, level: level), verdict: "valid", reason: nil)
            case .rejected(let reason):
                return Row(caseIndex: row.caseIndex, pieceIndex: row.pieceIndex, input: row.input,
                           output: output, verdict: "rejected", reason: reason)
            }
        }
        try write(rows, to: outPath)
    }

    private func write(_ rows: [Row], to path: String) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(rows).write(to: URL(fileURLWithPath: path))
    }
}

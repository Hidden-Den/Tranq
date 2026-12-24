import Testing
import Foundation
@testable import Tranq

/// Модель по сценарию: ответ считается из текста куска, вызовы запоминаются по порядку.
final class ScriptedBackend: CleanupBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var received: [String] = []
    private let script: @Sendable (String) throws -> String

    init(_ script: @escaping @Sendable (String) throws -> String) {
        self.script = script
    }

    /// Тексты, которые пришли модели, по порядку.
    var calls: [String] {
        lock.lock(); defer { lock.unlock() }
        return received
    }

    func complete(system: String, user: String, deadlines: CleanupDeadlines) async throws -> String {
        lock.lock(); received.append(user); lock.unlock()
        return try script(user)
    }
}

/// Модель, которая принимает несколько кусков сразу и отвечает на первые позже, чем на последние.
final class ParallelBackend: CleanupBackend, @unchecked Sendable {
    let maxParallelPieces: Int
    private let lock = NSLock()
    private var active = 0
    private var started = 0
    private(set) var peak = 0
    private let script: @Sendable (String) throws -> String
    private let telemetry: CleanupTelemetry?

    init(limit: Int, telemetry: CleanupTelemetry? = nil, _ script: @escaping @Sendable (String) throws -> String) {
        self.maxParallelPieces = limit
        self.telemetry = telemetry
        self.script = script
    }

    func complete(system: String, user: String, deadlines: CleanupDeadlines) async throws -> String {
        let order = lock.withLock { () -> Int in
            active += 1; started += 1; peak = max(peak, active)
            return started
        }
        defer { lock.withLock { active -= 1 } }
        // Замер пишет дочерняя задача, как поток внешнего API
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [telemetry] in await telemetry?.noteUsage(input: user.count, output: order, estimated: false) }
        }
        try await Task.sleep(nanoseconds: UInt64(max(1, 6 - order)) * 40_000_000)
        return try script(user)
    }
}

/// Очистка длинной речи по кускам. Каждый кусок проверяется валидатором отдельно,
/// и отказ по куску стоит одного абзаца: он вставляется как сказан, остальные чистые.
@MainActor
struct ChunkedCleanupTests {
    /// Длинная речь с паразитом «Ну,» в каждом предложении и своим номером раздела.
    private let long = (1...24).map {
        "Ну, в разделе \($0) надо поправить кнопку и проверить отступы на экране настроек."
    }.joined(separator: " ")

    /// Модель, которая просто убирает паразит.
    nonisolated private static func tidy(_ text: String) -> String {
        text.replacingOccurrences(of: "Ну, в", with: "В")
    }

    private func clean(_ text: String, backend: CleanupBackend, store: CleanupTelemetry? = nil) async -> CleanupResult {
        await ThoughtSynthesizer.shared.clean(
            text, level: .clean, targetBundleId: nil, firedSpellings: [], language: .ru,
            backend: backend, telemetry: store
        )
    }

    private func makeStore() -> CleanupTelemetry {
        CleanupTelemetry(storeURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("telemetry-\(UUID().uuidString).json"))
    }

    /// Длинная речь уходит кусками, каждый кусок становится абзацем.
    @Test func longDictationIsCleanedPieceByPiece() async {
        let stageOne = ThoughtSynthesizer.stageOne(long)
        let pieces = TranscriptChunker.chunks(stageOne)
        #expect(pieces.count > 1)

        let backend = ScriptedBackend { Self.tidy($0) }
        let result = await clean(long, backend: backend)
        #expect(backend.calls == pieces)
        #expect(result.text == pieces.map(Self.tidy).joined(separator: "\n\n"))
        #expect(result.fallback == nil)
    }

    /// Модель склеила абзацы куска в один: абзацы ставятся заново тем же правилом, что на этапе 1.
    /// Ответ со своими переводами строк и кусок без абзацев остаются как есть.
    @Test func mergedParagraphsAreRestored() {
        let input = "Первое. Второе. Третье.\n\nЧетвёртое. Пятое."
        let merged = "Первое. Второе. Третье. Четвёртое. Пятое."
        #expect(ThoughtSynthesizer.restoringParagraphs(merged, input: input) == input)
        #expect(ThoughtSynthesizer.restoringParagraphs("Первое.\nВторое. Третье. Четвёртое.", input: input)
            == "Первое.\nВторое. Третье. Четвёртое.")
        #expect(ThoughtSynthesizer.restoringParagraphs(merged, input: "Первое. Второе. Третье. Четвёртое. Пятое.") == merged)
    }

    /// Модель потеряла число в одном куске: валидатор отклоняет только его. Кусок чистится
    /// ещё раз по половинам, как сказана вставляется одна половина с потерей, соседи чистые.
    @Test func rejectedPieceFallsBackAlone() async throws {
        let stageOne = ThoughtSynthesizer.stageOne(long)
        let pieces = TranscriptChunker.chunks(stageOne)
        let broken = pieces.firstIndex { $0.contains("разделе 7 ") }!

        let backend = ScriptedBackend { piece in
            piece.contains("разделе 7 ") ? Self.tidy(piece).replacingOccurrences(of: "разделе 7 ", with: "разделе ") : Self.tidy(piece)
        }
        let result = await clean(long, backend: backend)
        var expected = pieces.map(Self.tidy)
        let halves = try #require(TranscriptChunker.halves(pieces[broken]))
        expected[broken] = [halves.first, halves.second]
            .map { $0.contains("разделе 7 ") ? $0 : Self.tidy($0) }.joined(separator: halves.gap)
        #expect(result.text == expected.joined(separator: "\n\n"))
        #expect(result.fallback == nil)
    }

    /// Запрос по одному куску не прошёл: этот кусок как сказан, остальные чистые.
    @Test func failedRequestFallsBackAlone() async {
        let stageOne = ThoughtSynthesizer.stageOne(long)
        let pieces = TranscriptChunker.chunks(stageOne)

        let backend = ScriptedBackend { piece in
            if piece == pieces[0] { throw CleanupBackendError.timeout }
            return Self.tidy(piece)
        }
        let result = await clean(long, backend: backend)
        var expected = pieces.map(Self.tidy)
        expected[0] = pieces[0]
        #expect(result.text == expected.joined(separator: "\n\n"))
        #expect(result.fallback == nil)
    }

    /// Не прошёл ни один кусок: всё как раньше, текст этапа 1 и причина первого отказа.
    @Test func everyPieceFailingKeepsTheReason() async {
        let result = await clean(long, backend: ScriptedBackend { _ in throw CleanupBackendError.timeout })
        #expect(result == CleanupResult(text: ThoughtSynthesizer.stageOne(long), fallback: .timeout))
    }

    /// Короткая диктовка идёт одним запросом, как и раньше.
    @Test func shortDictationIsOneRequest() async {
        let short = "Ну, в разделе 3 надо поправить кнопку и проверить отступы на экране настроек."
        let backend = ScriptedBackend { Self.tidy($0) }
        let result = await clean(short, backend: backend)
        #expect(backend.calls == [ThoughtSynthesizer.stageOne(short)])
        #expect(result.fallback == nil)
    }

    /// Куски идут одновременно, ответы приходят в обратном порядке, а абзацы стоят как сказаны.
    @Test func parallelPiecesKeepOrder() async {
        let pieces = TranscriptChunker.chunks(ThoughtSynthesizer.stageOne(long))
        let backend = ParallelBackend(limit: 4) { Self.tidy($0) }
        let result = await clean(long, backend: backend)
        #expect(result.text == pieces.map(Self.tidy).joined(separator: "\n\n"))
        #expect(backend.peak > 1)
        #expect(backend.peak <= min(4, pieces.count))
    }

    @Test func parallelLimitIsRespected() async {
        let pieces = (0..<7).map(String.init)
        let counter = ParallelBackend(limit: 2) { $0 }
        let result = await ThoughtSynthesizer.mapInOrder(pieces, limit: 2) { piece in
            (try? await counter.complete(system: "", user: piece, deadlines: .local(setting: 6))) ?? "сбой"
        }
        #expect(result == pieces)
        #expect(counter.peak == 2)
    }

    /// Отказ и сбой по одному куску при одновременной работе стоят только своего абзаца.
    @Test func parallelFailureFallsBackAlone() async {
        let pieces = TranscriptChunker.chunks(ThoughtSynthesizer.stageOne(long))
        let result = await clean(long, backend: ParallelBackend(limit: 4) { piece in
            if piece == pieces[0] { throw CleanupBackendError.timeout }
            return Self.tidy(piece)
        })
        var expected = pieces.map(Self.tidy)
        expected[0] = pieces[0]
        #expect(result.text == expected.joined(separator: "\n\n"))
        #expect(result.fallback == nil)
    }

    /// Замеры одновременных кусков не смешиваются: у каждого свой расход.
    @Test func parallelPiecesAreMeasuredSeparately() async {
        let pieces = TranscriptChunker.chunks(ThoughtSynthesizer.stageOne(long))
        let store = makeStore()
        _ = await clean(long, backend: ParallelBackend(limit: 4, telemetry: store) { Self.tidy($0) }, store: store)
        #expect(store.records.count == pieces.count)
        #expect(store.records.map(\.inputTokens).sorted() == pieces.map(\.count).sorted())
        #expect(Set(store.records.map(\.outputTokens)).count == pieces.count)
    }

    /// Срок локального куска растёт вместе с числом соседей, у одиночного запроса он прежний.
    @Test func localDeadlineCoversNeighbours() {
        #expect(CleanupDeadlines.local(setting: 6).total == 6)
        #expect(CleanupDeadlines.local(setting: 6, parallel: 2).total == 12)
        #expect(ExternalBackend(config: AIProviderConfig(baseURL: "", apiKey: "", model: "", providerID: "")).maxParallelPieces == 4)
    }

    /// Модель с запасным llama-cli не запускается двумя копиями.
    @Test func modelWithCLIFallbackStaysSequential() {
        #expect(LocalBackend(modelPath: "/tmp/неизвестная.gguf").maxParallelPieces == 1)
    }

    /// Каждый кусок это отдельный запрос и отдельный замер.
    @Test func everyPieceIsMeasured() async {
        let pieces = TranscriptChunker.chunks(ThoughtSynthesizer.stageOne(long))
        let store = makeStore()
        _ = await clean(long, backend: ScriptedBackend { Self.tidy($0) }, store: store)
        #expect(store.records.count == pieces.count)
        #expect(store.records.allSatisfy { $0.outcome == .success })
    }
}

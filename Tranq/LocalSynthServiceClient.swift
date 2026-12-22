import Foundation

/// Локальная очистка речи на моделях GGUF из каталога.
///
/// Основной путь — постоянный `LocalLLMServer`: модель уже в памяти, ответ за доли
/// секунды. Если сервер ещё загружается, диктовка ждёт его до `coldStartWait`; не дождалась
/// или сервер недоступен — идёт без очистки, а сервер догружается для следующих. `llama-cli` остаётся запасным путём только для моделей без `requiresServer`.
public final class LocalSynthServiceClient: ObservableObject {
    public static let shared = LocalSynthServiceClient()

    /// Сколько диктовка ждёт холодную модель. Замер журнала 23.12.2026, 126 запусков: 117 уложились
    /// в 3 с, обычный занимает 1,6 с. Без ожидания короткая фраза после простоя вставлялась сырой.
    static let coldStartWait: TimeInterval = 3

    /// Подмена исполнителя в тестах.
    public var mockService: TranqSynthProtocol?

    /// Разрешён ли запуск llama-cli как резервного пути.
    public var isCLIEnabled: Bool = true

    /// Путь к доступному исполняемому файлу llama-cli.
    public static var llamaCLIPath: String? {
        if let bundlePath = Bundle.main.path(forResource: "llama-cli", ofType: nil),
           FileManager.default.isExecutableFile(atPath: bundlePath) {
            return bundlePath
        }
        let searchPaths = ["/opt/homebrew/bin/llama-cli", "/usr/local/bin/llama-cli", "/usr/bin/llama-cli"]
        return searchPaths.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Подключён ли внешний исполнитель вместо встроенных llama-server и llama-cli.
    public var isServiceAvailable: Bool { mockService != nil }

    /// Есть ли хоть один способ выполнить локальный инференс.
    public var isEngineAvailable: Bool {
        mockService != nil || LocalLLMServer.isAvailable
    }

    private init() {}

    public func synthesize(
        transcript: String,
        stylePrompt: String,
        modelPath: String? = nil,
        timeout: TimeInterval = 4.0
    ) async -> LocalCompletion {
        guard HardwareWatchdog.evaluateInferenceSafety() == .allowed else { return .failed }

        if let mock = mockService {
            return Self.completion(await executeMockService(mock, transcript: transcript, stylePrompt: stylePrompt, timeout: timeout))
        }

        guard let modelPath, FileManager.default.fileExists(atPath: modelPath) else {
            AppLogger.shared.info("LocalSynthClient", "Локальная модель не передана — мгновенный откат на этап 1")
            return .failed
        }
        let prompt = "<transcript>\n\(transcript)\n</transcript>"
        let modelName = URL(fileURLWithPath: modelPath).lastPathComponent

        if LocalLLMServer.isAvailable {
            var ready = LocalLLMServer.shared.isReady(for: modelPath)
            if !ready {
                let started = Date()
                ready = await LocalLLMServer.shared.waitUntilReady(for: modelPath, timeout: min(Self.coldStartWait, timeout))
                AppLogger.shared.info("LocalSynthClient", ready ? "Дождались llama-server" : "llama-server ещё загружается",
                                      details: String(format: "ожидание %.2f с", Date().timeIntervalSince(started)))
            }
            // Не дождались: сервер догрузится в фоне, а эту диктовку обслужит llama-cli, если модель это позволяет
            if ready {
                AppLogger.shared.info("LocalSynthClient", "Инференс через llama-server", details: "Модель: \(modelName)")
                switch await LocalLLMServer.shared.complete(system: stylePrompt, user: prompt, modelPath: modelPath, timeout: timeout) {
                case .text(let raw):
                    return Self.completion(Self.cleanModelOutput(raw))
                case .truncated:
                    // llama-cli оборвал бы тот же ответ так же, только позже: прогонять второй раз незачем
                    return .truncated
                case .failed:
                    break
                }
            }
        }

        guard allowsCLIFallback(modelPath: modelPath) else {
            AppLogger.shared.info("LocalSynthClient", "Модель работает только через llama-server — откат на этап 1", details: "Модель: \(modelName)")
            return .failed
        }
        guard isCLIEnabled, let cliPath = Self.llamaCLIPath else {
            AppLogger.shared.info("LocalSynthClient", "Локальный исполнитель недоступен — откат на этап 1")
            return .failed
        }
        AppLogger.shared.info("LocalSynthClient", "Инференс через llama-cli", details: "Модель: \(modelName)")
        return Self.completion(await Task.detached(priority: .userInitiated) {
            Self.runCLISynthesis(cliPath: cliPath, modelPath: modelPath, prompt: prompt, stylePrompt: stylePrompt, timeout: timeout)
        }.value)
    }

    /// Текст исполнителя, который о причине окончания не сообщает: подмена и llama-cli.
    private static func completion(_ text: String?) -> LocalCompletion {
        text.map(LocalCompletion.text) ?? .failed
    }

    /// Запасной путь через llama-cli закрыт для моделей, которые работают только через llama-server:
    /// встроенный llama-cli может не знать их архитектуру и шаблон чата.
    func allowsCLIFallback(modelPath: String) -> Bool {
        SLMModelStore.model(forPath: modelPath)?.requiresServer != true
    }

    /// Поднимает модель заранее, пока человек ещё говорит.
    public func prewarm(modelPath: String) {
        guard HardwareWatchdog.evaluateInferenceSafety() == .allowed,
              LocalLLMServer.isAvailable,
              FileManager.default.fileExists(atPath: modelPath) else { return }
        LocalLLMServer.shared.prewarm(modelPath: modelPath)
    }

    // MARK: - Исполнители

    private func executeMockService(
        _ service: TranqSynthProtocol,
        transcript: String,
        stylePrompt: String,
        timeout: TimeInterval
    ) async -> String? {
        await withCheckedContinuation { continuation in
            var isResumed = false
            let resumeLock = NSLock()
            let safeResume: (String?) -> Void = { result in
                resumeLock.lock()
                defer { resumeLock.unlock() }
                guard !isResumed else { return }
                isResumed = true
                continuation.resume(returning: result)
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { safeResume(nil) }
            service.synthesize(prompt: transcript, systemPrompt: stylePrompt, options: [:]) { result, error in
                if let error {
                    AppLogger.shared.warn("LocalSynthClient", "Ошибка mock синтеза: \(error.localizedDescription)")
                    safeResume(nil)
                } else {
                    safeResume(result)
                }
            }
        }
    }

    private static func runCLISynthesis(cliPath: String, modelPath: String, prompt: String, stylePrompt: String, timeout: TimeInterval) -> String? {
        let arguments = [
            "-m", modelPath,
            "-sys", stylePrompt,
            "-p", prompt,
            "-n", "256",
            "--temp", "0.0",
            "-ngl", "99",
            "-st",
            "--no-display-prompt",
            "--simple-io"
        ]
        guard let result = ProcessRunner.run(cliPath, arguments: arguments, timeout: timeout) else {
            AppLogger.shared.error("LocalSynthClient", "Ошибка запуска llama-cli")
            return nil
        }
        guard !result.timedOut, !result.stdout.isEmpty else {
            if result.timedOut { AppLogger.shared.warn("LocalSynthClient", "llama-cli не уложился в \(Int(timeout)) с") }
            return nil
        }

        let lines = result.stdout.components(separatedBy: .newlines)
        var resultLines: [String] = []
        if lines.contains(where: { $0.hasPrefix("> ") }) {
            var recording = false
            for line in lines {
                if line.hasPrefix("> ") { recording = true; continue }
                if recording {
                    if line.hasPrefix("[ Prompt:") || line.hasPrefix("Exiting...") { break }
                    resultLines.append(line)
                }
            }
        } else {
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("[ Prompt:") || trimmed.hasPrefix("Exiting...")
                    || trimmed.hasPrefix("system_info:") || trimmed.hasPrefix("llama_") { continue }
                resultLines.append(line)
            }
        }
        return cleanModelOutput(resultLines.joined(separator: "\n"))
    }

    /// Убирает повтор исходника, служебные заголовки и обрамляющие кавычки из ответа модели.
    static func cleanModelOutput(_ raw: String) -> String? {
        var clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.contains("</transcript>") {
            clean = clean.components(separatedBy: "</transcript>").last?.trimmingCharacters(in: .whitespacesAndNewlines) ?? clean
        }
        let sectionPatterns = [
            #"(?is).*(?:очищенный|исправленный|отредактированный)\s+текст\s*:\s*"#,
            #"(?is).*результат\s*:\s*"#
        ]
        for pattern in sectionPatterns {
            if let match = clean.range(of: pattern, options: .regularExpression) {
                let extracted = String(clean[match.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !extracted.isEmpty {
                    clean = extracted
                    break
                }
            }
        }
        if clean.count >= 2,
           (clean.hasPrefix("\"") && clean.hasSuffix("\"")) || (clean.hasPrefix("«") && clean.hasSuffix("»")) {
            clean = String(clean.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return clean.isEmpty ? nil : clean
    }
}

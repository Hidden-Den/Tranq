import Testing
import AppKit
@testable import Tranq

/// Чужое приложение: отвечает заготовками, а ⌘C пишет в отдельный буфер.
@MainActor
private final class FakeApp {
    let pasteboard = NSPasteboard(name: .init("tranq.tests.\(UUID().uuidString)"))
    var answers: [AccessibilitySelection]
    var copied: String?
    var copies = 0
    var pasted: String?
    var front: pid_t = 7
    var secure = false
    /// Сколько ⌘C остаются без ответа.
    var ignoredCopies = 0
    var sinceInput = TimeInterval.infinity

    init(_ answers: AccessibilitySelection...) {
        self.answers = answers
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setString("прежний буфер", forType: .string)
        item.setData(Data([1, 2, 3]), forType: .init("tranq.custom"))
        pasteboard.writeObjects([item])
    }

    func service() -> SelectionService {
        SelectionService(
            pasteboard: pasteboard,
            readAccessibility: { [self] _ in answers.count > 1 ? answers.removeFirst() : answers[0] },
            sendCopy: { [self] _ in
                copies += 1
                if ignoredCopies > 0 { ignoredCopies -= 1; return }
                guard let copied else { return }
                pasteboard.clearContents()
                pasteboard.setString(copied, forType: .string)
            },
            sendPaste: { [self] _ in pasted = pasteboard.string(forType: .string); return true },
            frontmostPid: { [self] in front }, isSecureInput: { [self] in secure },
            secondsSinceInput: { [self] in sinceInput },
            copyTimeout: 0.1, pasteSettle: 0.05, focusReturn: 0
        )
    }

    var isBufferIntact: Bool {
        pasteboard.string(forType: .string) == "прежний буфер" && pasteboard.data(forType: .init("tranq.custom")) == Data([1, 2, 3])
    }

    /// Ждёт возврата буфера: при полном прогоне главный поток бывает занят дольше любой паузы.
    func returnsBuffer() async -> Bool {
        for _ in 0..<100 where !isBufferIntact { try? await Task.sleep(for: .milliseconds(20)) }
        return isBufferIntact
    }

    static func target(_ bundleId: String = "test.app") -> FocusSnapshot { .init(pid: 7, bundleIdentifier: bundleId, appName: "Тест") }
    static func field(_ text: String, at location: Int = 0, editable: Bool = true) -> AccessibilitySelection {
        .text(text, range: NSRange(location: location, length: text.utf16.count), bounds: nil, isEditable: editable)
    }
}

@MainActor
struct SelectionServiceTests {
    private func refusal(_ app: FakeApp, _ bundleId: String = "test.app") async -> EditRefusal? {
        if case .failure(let refusal) = await app.service().read(FakeApp.target(bundleId)) { return refusal }
        return nil
    }

    @Test func accessibilityAnswerNeedsNoClipboard() async throws {
        let app = FakeApp(FakeApp.field("слово", at: 3))
        let selection = try await app.service().read(FakeApp.target()).get()
        #expect(selection.text == "слово")
        #expect(selection.range == NSRange(location: 3, length: 5))
        #expect(app.copies == 0)
    }

    @Test func silentAppIsReadThroughCopyAndBufferReturns() async throws {
        let app = FakeApp(.silent(wakesUp: true))
        app.copied = "из Claude"
        #expect(try await app.service().read(FakeApp.target()).get().text == "из Claude")
        #expect(app.isBufferIntact)
    }

    @Test func refusals() async {
        #expect(await refusal(FakeApp(.empty)) == .nothingSelected)
        #expect(await refusal(FakeApp(FakeApp.field("  \n"))) == .nothingSelected)
        #expect(await refusal(FakeApp(.secure)) == .secureInput)
        #expect(await refusal(FakeApp(FakeApp.field(String(repeating: "я", count: 2501)))) == .tooLong)
        #expect(await refusal(FakeApp(FakeApp.field(String(repeating: "я", count: 2500)))) == nil)
        #expect(await refusal(FakeApp(.silent(wakesUp: false))) == .nothingSelected)
        let password = FakeApp(FakeApp.field("секрет"))
        password.secure = true
        #expect(await refusal(password) == .secureInput)
    }

    /// Пустое выделение от Accessibility — окончательный ответ, ⌘C не отправляется.
    @Test func emptySelectionIsFinal() async {
        let app = FakeApp(.empty)
        app.copied = "лишнее"
        #expect(await refusal(app) == .nothingSelected)
        #expect(app.copies == 0)
    }

    @Test func codeEditorIsNeverCopiedFrom() async throws {
        let silent = FakeApp(.silent(wakesUp: true))
        silent.copied = "вся строка"
        #expect(await refusal(silent, "com.google.antigravity") == .unreadable)
        #expect(silent.copies == 0)
        let awake = FakeApp(.silent(wakesUp: true), FakeApp.field("слово"))
        #expect(try await awake.service().read(FakeApp.target("com.microsoft.VSCode")).get().text == "слово")
    }

    /// Приложение скопировало позже срока: прежний буфер всё равно возвращается.
    @Test func lateCopyDoesNotLeaveSelectionInBuffer() async throws {
        let app = FakeApp(.silent(wakesUp: true))
        #expect(await refusal(app) == .nothingSelected)
        app.pasteboard.clearContents()
        app.pasteboard.setString("поздно", forType: .string)
        #expect(await app.returnsBuffer())
    }

    /// Человек сам скопировал после отказа: его текст не затирается.
    @Test func ownCopyAfterRefusalSurvives() async throws {
        let app = FakeApp(.silent(wakesUp: true))
        #expect(await refusal(app) == .nothingSelected)
        app.sinceInput = 0
        app.pasteboard.clearContents()
        app.pasteboard.setString("моё", forType: .string)
        try await Task.sleep(for: .milliseconds(250))
        #expect(app.pasteboard.string(forType: .string) == "моё")
    }

    /// Tranq сам записал текст в буфер, пока ждал опоздавшего ⌘C.
    @Test func tranqCopyAfterRefusalSurvives() async throws {
        let app = FakeApp(.silent(wakesUp: true))
        #expect(await refusal(app) == .nothingSelected)
        InsertionService.shared.copyToPasteboard(text: "правка", pasteboard: app.pasteboard)
        try await Task.sleep(for: .milliseconds(250))
        #expect(app.pasteboard.string(forType: .string) == "правка")
    }

    /// Сочетание нажали дважды подряд: чтения идут по очереди и не принимают текст друг друга за буфер.
    @Test func overlappingReadsKeepBuffer() async throws {
        let app = FakeApp(.silent(wakesUp: true))
        app.copied = "выделено"
        app.ignoredCopies = 1
        let service = app.service()
        async let first = service.read(FakeApp.target())
        async let second = service.read(FakeApp.target())
        let texts = await [first, second].compactMap { try? $0.get().text }
        #expect(texts == ["выделено"])
        #expect(app.isBufferIntact)
    }

    /// Новая правка сразу после замены: прежний буфер возвращается, а не вставленный текст.
    @Test func readRightAfterReplaceKeepsBuffer() async throws {
        let app = FakeApp(.silent(wakesUp: true))
        app.copied = "слово"
        let selection = SelectedText(text: "слово", target: FakeApp.target())
        #expect(await app.service().replace(selection, with: "новое"))
        #expect(try await app.service().read(FakeApp.target()).get().text == "слово")
        #expect(app.isBufferIntact)
    }

    /// Чтение встало в очередь раньше, чем замена вернула буфер: оно ждёт возврата.
    @Test func readQueuedDuringReplaceWaitsForBuffer() async throws {
        let app = FakeApp(.silent(wakesUp: true))
        app.copied = "слово"
        let service = app.service()
        async let first = service.replace(SelectedText(text: "слово", target: FakeApp.target()), with: "новое")
        async let reads = [service.read(FakeApp.target()), service.read(FakeApp.target()), service.read(FakeApp.target())]
        #expect(await first)
        #expect(try await reads.map { try $0.get().text } == ["слово", "слово", "слово"])
        #expect(app.pasted == "новое")
        #expect(await app.returnsBuffer())
    }

    @Test func replacePastesAndReturnsBuffer() async throws {
        let app = FakeApp(FakeApp.field("слово", at: 3))
        let selection = try await app.service().read(FakeApp.target()).get()
        #expect(await app.service().replace(selection, with: "новое"))
        #expect(app.pasted == "новое")
        #expect(await app.returnsBuffer())
    }

    /// Скопированное человеком сразу после замены не затирается.
    @Test func ownCopyAfterReplaceSurvives() async throws {
        let app = FakeApp(FakeApp.field("слово"))
        let selection = try await app.service().read(FakeApp.target()).get()
        #expect(await app.service().replace(selection, with: "новое"))
        app.pasteboard.clearContents()
        app.pasteboard.setString("моё", forType: .string)
        try await Task.sleep(for: .milliseconds(250))
        #expect(app.pasteboard.string(forType: .string) == "моё")
    }

    @Test func nothingIsPastedWhenSelectionIsGone() async throws {
        let selection = SelectedText(text: "слово", target: FakeApp.target(), range: NSRange(location: 3, length: 5))
        let changed: [AccessibilitySelection] = [
            .empty, .secure, FakeApp.field("другое", at: 3), FakeApp.field("слово", at: 9),
            FakeApp.field("слово", at: 3, editable: false), .silent(wakesUp: false)
        ]
        for answer in changed {
            let app = FakeApp(answer)
            app.copied = "слово"
            #expect(await !app.service().replace(selection, with: "новое"), "\(answer)")
            #expect(app.pasted == nil)
            #expect(app.isBufferIntact)
        }
        let away = FakeApp(FakeApp.field("слово", at: 3))
        away.front = 8
        #expect(await !away.service().replace(selection, with: "новое"))
        #expect(away.pasted == nil)
    }

    /// Прочитано через ⌘C, а к замене дерево проснулось: переносы строк могут отличаться.
    @Test func copiedSelectionMatchesAwakenedField() async {
        let selection = SelectedText(text: "раз\n\nдва", target: FakeApp.target())
        #expect(await FakeApp(FakeApp.field("раз\nдва")).service().replace(selection, with: "новое"))
        let silent = FakeApp(.silent(wakesUp: true))
        silent.copied = "раз\n\nдва"
        #expect(await silent.service().replace(selection, with: "новое"))
        #expect(silent.pasted == "новое")
    }

    /// Выделения нет: текст встаёт в курсор, а что ответило поле, не важно.
    @Test func newTextIsPastedAtCursor() async {
        for answer in [AccessibilitySelection.empty, .silent(wakesUp: true), .silent(wakesUp: false)] {
            let app = FakeApp(answer)
            #expect(await app.service().replace(.cursor(in: FakeApp.target()), with: "новое"), "\(answer)")
            #expect(app.pasted == "новое")
            #expect(app.copies == 0)
            #expect(await app.returnsBuffer())
        }
    }

    @Test func newTextNeedsSameAppAndOpenField() async {
        let away = FakeApp(.empty)
        away.front = 8
        let secure = FakeApp(.empty)
        secure.secure = true
        for app in [away, secure, FakeApp(.secure)] {
            #expect(await !app.service().replace(.cursor(in: FakeApp.target()), with: "новое"))
            #expect(app.pasted == nil)
            #expect(app.isBufferIntact)
        }
    }

    /// Пока модель писала, в том же приложении выделили текст: новый стёр бы его.
    @Test func newTextDoesNotReplaceLaterSelection() async {
        for editable in [true, false] {
            let app = FakeApp(FakeApp.field("важный абзац", editable: editable))
            #expect(await !app.service().replace(.cursor(in: FakeApp.target()), with: "новое"))
            #expect(app.pasted == nil)
            #expect(app.isBufferIntact)
        }
        let spaces = FakeApp(FakeApp.field(" "))
        #expect(await spaces.service().replace(.cursor(in: FakeApp.target()), with: "новое"))
    }
}

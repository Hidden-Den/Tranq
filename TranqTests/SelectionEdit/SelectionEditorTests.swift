import Testing
import AppKit
@testable import Tranq

private struct FakeEditBackend: EditBackend {
    var reply: String
    var onRequest: (String) -> Void = { _ in }
    func complete(system: String, user: String, characters: Int) async throws -> String { onRequest(user); return reply }
}

struct SelectionEditorTests {
    private func edit(_ text: String, reply: String) async throws -> String {
        try await SelectionEditor.edit(text, command: "исправь", backend: FakeEditBackend(reply: reply))
    }

    @Test func edgesOfSelectionSurvive() async throws {
        #expect(try await edit(" слово\n", reply: "Слово") == " Слово\n")
        #expect(try await edit("слово", reply: "\n Слово ") == "Слово")
    }

    @Test func wrappersOfTheModelAreRemoved() async throws {
        #expect(try await edit("слово", reply: "<think>думаю</think><text>Слово</text>") == "Слово")
        #expect(try await edit("слово", reply: "«Новое слово»") == "Новое слово")
        #expect(try await edit("«слово»", reply: "«Слово»") == "«Слово»")
        #expect(try await edit("альфа и бета", reply: "«Альфа» и «Бета»") == "«Альфа» и «Бета»")
        // Слово «результат» в самом тексте не служебный заголовок
        #expect(try await edit("итог", reply: "Результат: 5 из 7") == "Результат: 5 из 7")
    }

    @Test func emptyReplyIsAFailure() async {
        await #expect(throws: CleanupBackendError.empty) { try await edit("слово", reply: " <text></text> ") }
    }

    @Test func requestKeepsTextAndCommandApart() async throws {
        var user = ""
        _ = try await SelectionEditor.edit(" текст ", command: "короче", backend: FakeEditBackend(reply: "т") { user = $0 })
        #expect(user == "<text>текст</text>\n<command>короче</command>")
    }

    /// Замер и приложение должны спрашивать модель одинаково.
    @Test func promptMatchesTheMeasuredOne() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("scripts/eval-edit-prompt.txt")
        let parts = try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n---\n")
        let trim = { (s: String) in s.trimmingCharacters(in: .whitespacesAndNewlines) }
        #expect(trim(SelectionEditor.prompt) == trim(parts[0]))
        #expect(SelectionEditor.request(text: "{text}", command: "{command}") == trim(parts[1]))
    }

    @Test func waitingGrowsWithLength() {
        #expect(SelectionEditor.localTimeout(characters: 2500) > SelectionEditor.localTimeout(characters: 100) + 40)
    }

    @Test func cutReplyIsNoticedInBothFormats() {
        #expect(ExternalBackend.isCutByLength(#"data: {"choices":[{"delta":{},"finish_reason":"length"}]}"#))
        #expect(ExternalBackend.isCutByLength(#"data: {"type":"message_delta","delta":{"stop_reason":"max_tokens"}}"#))
        #expect(!ExternalBackend.isCutByLength(#"data: {"choices":[{"delta":{},"finish_reason":"stop"}]}"#))
        #expect(!ExternalBackend.isCutByLength(#"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#))
    }

    private func marked(_ old: String, _ new: String) -> [String] {
        EditDiff.changes(from: old, to: new).added.map { (new as NSString).substring(with: $0) }
    }

    @Test func onlyChangedWordsAreMarked() {
        #expect(marked("скинь пожалуста отчет до пятницы вечером", "скинь пожалуйста отчёт до пятницы вечером") == ["пожалуйста отчёт"])
        #expect(marked("раз два три", "раз, два три") == [","])
        #expect(marked("раз два три", "раз два три").isEmpty)
        #expect(marked("раз два три", "раз три").isEmpty)
        #expect(marked("раз 👍🏽 два три", "раз 👍🏽 два пять") == ["пять"])
    }

    @Test func removedWordsAreFoundInSource() {
        let removed = EditDiff.changes(from: "ну вот раз два", to: "раз два").removed.map { ("ну вот раз два" as NSString).substring(with: $0) }
        #expect(removed == ["ну вот"])
    }

    /// Таблица из одних знаков: общее начало не считается, слишком большое сравнение пропускается.
    @Test func hugeComparisonIsSkipped() {
        let old = String(repeating: "1,", count: 1200), new = String(repeating: "2;", count: 1200)
        #expect(EditDiff.changes(from: old, to: new) == EditDiff.Changes())
        #expect(marked(old + "раз", old + "два") == ["два"])
    }

    @Test func rewrittenTextHasNoMarks() {
        #expect(marked("раз два три четыре", "совсем другой новый текст").isEmpty)
        #expect(marked("раз два", "раз пять") == ["пять"])
    }

    @Test func historyNoteKeepsSourceAndReadsOldNotes() throws {
        let note = TranscriptionItem(date: "23.12.2026, 12:00", text: "стало", duration: "—", sourceText: "было", command: "исправь")
        let read = try JSONDecoder().decode(TranscriptionItem.self, from: JSONEncoder().encode(note.withText("правлено")))
        #expect(read.sourceText == "было")
        #expect(read.command == "исправь")
        let old = #"{"id":"\#(UUID().uuidString)","date":"1","text":"т","duration":"—"}"#
        #expect(try JSONDecoder().decode(TranscriptionItem.self, from: Data(old.utf8)).sourceText == nil)
    }

    @Test func cardMovesAwayFromSelection() {
        let screen = ScreenGeometry(frame: CGRect(x: 0, y: 0, width: 1000, height: 800), visibleFrame: CGRect(x: 0, y: 50, width: 1000, height: 720))
        func place(_ selection: CGRect?, _ position: OverlayPosition = .top) -> CGRect {
            OverlayPlacement.cardRect(size: CGSize(width: 420, height: 160), position: position, screen: screen, window: nil, selection: selection)
        }
        let usual = place(nil)
        #expect(usual.maxY == 762)
        #expect(place(CGRect(x: 300, y: 100, width: 200, height: 20)) == usual)
        // Сверху места нет: окно встаёт под выделением
        #expect(place(CGRect(x: 300, y: 700, width: 200, height: 20)).maxY == 692)
        // Снизу окно поднимается над полем ввода
        #expect(place(CGRect(x: 300, y: 80, width: 200, height: 40), .bottom).minY == 128)
        #expect(place(screen.frame) == usual)
    }
}

@MainActor
struct EditCardModelTests {
    private func make(_ answers: [Bool] = [true]) -> (EditCardModel, () -> [EditOutcome], () -> [Bool]) {
        var (answers, outcomes, visible) = (answers, [EditOutcome](), [Bool]())
        let selection = SelectedText(text: "было", target: .init(pid: 1, bundleIdentifier: nil, appName: "Т"))
        let model = EditCardModel(proposal: .init(selection: selection, command: "к", result: "стало"),
                                  replace: { _ in answers.removeFirst() }, onClose: { outcomes.append($0) })
        model.setVisible = { visible.append($0) }
        return (model, { outcomes }, { visible })
    }

    private func settle() async { try? await Task.sleep(for: .milliseconds(40)) }

    @Test func returnReplacesOnce() async {
        let (model, outcomes, _) = make()
        model.text = "поправлено"
        model.confirm(); model.confirm(); model.cancel(); model.interrupt()
        await settle()
        #expect(outcomes() == [.replaced("поправлено")])
    }

    @Test func failedReplaceOffersCopy() async {
        let (model, outcomes, visible) = make([false])
        model.confirm()
        await settle()
        #expect(model.isNotReplaced)
        #expect(visible() == [false, true])
        #expect(outcomes().isEmpty)
        model.confirm()
        #expect(outcomes() == [.copied("стало")])
    }

    /// Новая запись во время замены: окно не возвращается поверх неё, текст уходит в историю.
    @Test func recordingDuringFailedReplaceKeepsCardClosed() async {
        let (model, outcomes, visible) = make([false])
        model.confirm(); model.interrupt()
        await settle()
        #expect(outcomes() == [.interrupted("стало")])
        #expect(!visible().contains(true))
    }

    /// Прежнее окно дождалось замены после открытия следующего и закрывает только себя.
    @Test func lateReplaceDoesNotCloseNextCard() async {
        let presenter = EditCardPresenter()
        let selection = SelectedText(text: "было", target: .init(pid: 1, bundleIdentifier: nil, appName: "Т"))
        var outcomes: [EditOutcome] = []
        presenter.present(.init(selection: selection, command: "к", result: "первое"), isShown: false,
                          replace: { _ in try? await Task.sleep(for: .milliseconds(20)); return true }, onClose: { outcomes.append($0) })
        presenter.model?.confirm()
        presenter.present(.init(selection: selection, command: "к", result: "второе"), isShown: false,
                          replace: { _ in true }, onClose: { _ in })
        for _ in 0..<100 where outcomes.isEmpty { try? await Task.sleep(for: .milliseconds(20)) }
        #expect(outcomes == [.replaced("первое")])
        #expect(presenter.model?.text == "второе")
        #expect(presenter.panel != nil)
        presenter.model?.cancel()
        #expect(presenter.model == nil)
    }

    @Test func closingWithoutReplace() {
        let (cancelled, first, _) = make()
        cancelled.cancel(); cancelled.confirm()
        #expect(first() == [.cancelled])
        let (interrupted, second, _) = make()
        interrupted.interrupt()
        #expect(second() == [.interrupted("стало")])
    }
}

@MainActor
struct EditCardPanelTests {
    private func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], characters: String = "") -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                         characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    /// Окно не показывается: проверяется только разбор клавиш.
    private func make() -> (EditCardPanel, NSTextView) {
        let panel = EditCardPanel(contentRect: CGRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        let editor = NSTextView(frame: CGRect(x: 0, y: 0, width: 200, height: 100))
        editor.string = "текст"
        panel.contentView?.addSubview(editor)
        panel.makeFirstResponder(editor)
        return (panel, editor)
    }

    @Test func plainKeysControlTheCard() {
        let (panel, _) = make()
        var log: [String] = []
        panel.onReturn = { log.append("return") }
        panel.onEscape = { log.append("esc") }
        panel.onTab = { log.append("tab") }
        for code: UInt16 in [36, 76, 53, 48] { panel.sendEvent(press(code)) }
        #expect(log == ["return", "return", "esc", "tab"])
    }

    @Test func shiftReturnDoesNotReplace() {
        let (panel, _) = make()
        var replaced = false
        panel.onReturn = { replaced = true }
        panel.sendEvent(press(36, .shift, characters: "\r"))
        #expect(!replaced)
    }

    @Test func returnBelongsToInputMethodWhileComposing() {
        let (panel, editor) = make()
        var replaced = false
        panel.onReturn = { replaced = true }
        editor.setMarkedText("か", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        panel.sendEvent(press(36, characters: "\r"))
        #expect(!replaced)
    }

    /// Раскладка русская: символ другой, код клавиши тот же.
    @Test func editingCommandsWorkInRussianLayout() {
        let (panel, editor) = make()
        #expect(panel.performKeyEquivalent(with: press(0, .command, characters: "ф")))
        #expect(editor.selectedRange() == NSRange(location: 0, length: 5))
        #expect(!panel.performKeyEquivalent(with: press(12, .command, characters: "й")))
    }
}

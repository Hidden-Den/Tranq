import SwiftUI
import AppKit
import Combine

/// Окно принимает клавиатуру, не выводя Tranq вперёд: выделение в чужом приложении остаётся.
final class EditCardPanel: NSPanel {
    var onReturn: () -> Void = {}
    var onEscape: () -> Void = {}
    var onTab: () -> Void = {}

    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }

    private var editor: NSTextView? { firstResponder as? NSTextView }

    override func sendEvent(_ event: NSEvent) {
        // Набор через подсказки ввода сам пользуется Return, Esc и Tab
        guard event.type == .keyDown, editor?.hasMarkedText() != true else { return super.sendEvent(event) }
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        switch event.keyCode {
        // Shift+Return остаётся переносом строки. Условие `where` действует только на один образец, поэтому повторено
        case 36 where modifiers.isEmpty, 76 where modifiers.isEmpty: onReturn()
        case 53: onEscape()
        case 48 where modifiers.isEmpty: onTab()
        default: super.sendEvent(event)
        }
    }

    /// Меню Tranq не активно, пока впереди чужое приложение, поэтому правка текста разбирает команды сама.
    /// По кодам клавиш: в русской раскладке символы другие.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard let editor, modifiers == .command || modifiers == [.command, .shift] else { return super.performKeyEquivalent(with: event) }
        switch (event.keyCode, modifiers == .command) {
        case (0, true): editor.selectAll(nil)
        case (6, true): editor.undoManager?.undo()
        case (6, false): editor.undoManager?.redo()
        case (7, true): editor.cut(nil)
        case (8, true): editor.copy(nil)
        case (9, true): editor.pasteAsPlainText(nil)
        default: return super.performKeyEquivalent(with: event)
        }
        return true
    }
}

/// Размер окна задаёт только `EditCardPresenter`: собственные ограничения SwiftUI не дали бы ему измениться.
final class EditCardHostingView: NSHostingView<EditCardView> {
    required init(rootView: EditCardView) {
        super.init(rootView: rootView)
        sizingOptions = []
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) не используется") }

    /// Окно могло потерять клавиатуру: первый щелчок всё равно нажимает кнопку.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Показывает окно с результатом и следит за его размером. Одновременно открыто одно.
@MainActor
final class EditCardPresenter {
    static let shared = EditCardPresenter()

    private(set) var panel: EditCardPanel?
    private(set) var model: EditCardModel?
    private var subscription: AnyCancellable?

    /// `isShown` выключают тесты: окно собирается и меняет размер, но на экране не появляется.
    func present(_ proposal: EditProposal, isShown: Bool = true, replace: @escaping (String) async -> Bool, onClose: @escaping (EditOutcome) -> Void) {
        dismiss()
        var opened: EditCardModel?
        let model = EditCardModel(proposal: proposal, replace: replace) { [weak self] outcome in
            // Прежнее окно могло дождаться замены, когда уже открыто следующее
            if let self, self.model === opened { self.tearDown() }
            opened = nil
            onClose(outcome)
        }
        let panel = makePanel(model)
        opened = model
        self.model = model
        self.panel = panel
        model.setVisible = { [weak panel] visible in
            if visible { panel?.makeKeyAndOrderFront(nil) } else { panel?.orderOut(nil) }
        }
        place()
        // Новое значение публикуется до записи в свойство, поэтому берётся из события
        subscription = model.$text.dropFirst().sink { [weak self] text in
            self?.resize(text: text)
        }
        if isShown { panel.makeKeyAndOrderFront(nil) }
    }

    /// Новая запись: окно закрывается, результат уходит в историю.
    func dismiss() { model?.interrupt() }

    private func tearDown() {
        subscription = nil
        panel?.orderOut(nil)
        panel = nil
        model = nil
    }

    func makePanel(_ model: EditCardModel) -> EditCardPanel {
        let panel = EditCardPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = .statusBar
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.appearance = NSApp.effectiveAppearance
        panel.contentView = EditCardHostingView(rootView: EditCardView(model: model))
        panel.initialFirstResponder = nil
        panel.onReturn = { [weak model] in model?.confirm() }
        panel.onEscape = { [weak model] in model?.cancel() }
        panel.onTab = { [weak panel, weak model] in
            guard let panel, let editor = panel.contentView?.firstTextView else { return }
            model?.showsOriginal = false
            editor.isEditable = true
            panel.makeFirstResponder(editor)
        }
        return panel
    }

    /// Высота идёт за текстом, а место остаётся: окно могли передвинуть.
    private func resize(text: String) {
        guard let panel, let model else { return }
        var frame = panel.frame
        let height = EditCardMetrics.height(text, model.proposal.selection.text)
        guard height != frame.height else { return }
        if AppPreferences.shared.overlayPosition == .top { frame.origin.y -= height - frame.height }
        frame.size.height = height
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    private func place() {
        guard let panel, let model else { return }
        let selection = model.proposal.selection
        let window = WindowHighlightManager.focusedWindowRect()
        let screens = NSScreen.screens
        let index = OverlayPlacement.screenIndex(for: selection.bounds ?? window, among: screens.map(\.frame))
        guard let screen = index.map({ screens[$0] }) ?? NSScreen.main ?? screens.first else { return }
        let frame = OverlayPlacement.cardRect(
            size: CGSize(width: EditCardMetrics.width, height: EditCardMetrics.height(model.text, selection.text)),
            position: AppPreferences.shared.overlayPosition,
            screen: ScreenGeometry(frame: screen.frame, visibleFrame: screen.visibleFrame, notchHeight: screen.safeAreaInsets.top),
            window: window,
            selection: selection.bounds
        )
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }
}

private extension NSView {
    var firstTextView: NSTextView? {
        if let text = self as? NSTextView { return text }
        for view in subviews { if let found = view.firstTextView { return found } }
        return nil
    }
}

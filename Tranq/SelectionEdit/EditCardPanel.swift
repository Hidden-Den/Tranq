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

/// Показывает окно с результатом и следит за его размером. Одновременно открыто одно.
@MainActor
final class EditCardPresenter {
    static let shared = EditCardPresenter()

    private var panel: EditCardPanel?
    private var model: EditCardModel?
    private var subscription: AnyCancellable?

    func present(_ proposal: EditProposal, replace: @escaping (String) async -> Bool, onClose: @escaping (EditOutcome) -> Void) {
        dismiss()
        let model = EditCardModel(proposal: proposal, replace: replace) { [weak self] outcome in
            self?.tearDown()
            onClose(outcome)
        }
        let panel = makePanel(model)
        self.model = model
        self.panel = panel
        model.setVisible = { [weak panel] visible in
            if visible { panel?.makeKeyAndOrderFront(nil) } else { panel?.orderOut(nil) }
        }
        place(text: model.text)
        // Новое значение публикуется до записи в свойство, поэтому берётся из события
        subscription = model.$text.combineLatest(model.$showsOriginal).dropFirst().sink { [weak self] text, showsOriginal in
            self?.resize(text: showsOriginal ? proposal.selection.text : text)
        }
        panel.makeKeyAndOrderFront(nil)
    }

    /// Новая запись: окно закрывается, результат уходит в историю.
    func dismiss() { model?.interrupt() }

    private func tearDown() {
        subscription = nil
        panel?.orderOut(nil)
        panel = nil
        model = nil
    }

    private func makePanel(_ model: EditCardModel) -> EditCardPanel {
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
        panel.contentView = NSHostingView(rootView: EditCardView(model: model))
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
        guard let panel else { return }
        var frame = panel.frame
        let height = EditCardMetrics.height(text)
        guard height != frame.height else { return }
        if AppPreferences.shared.overlayPosition == .top { frame.origin.y -= height - frame.height }
        frame.size.height = height
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    private func place(text: String) {
        guard let panel, let selection = model?.proposal.selection else { return }
        let window = WindowHighlightManager.focusedWindowRect()
        let screens = NSScreen.screens
        let index = OverlayPlacement.screenIndex(for: selection.bounds ?? window, among: screens.map(\.frame))
        guard let screen = index.map({ screens[$0] }) ?? NSScreen.main ?? screens.first else { return }
        let frame = OverlayPlacement.cardRect(
            size: CGSize(width: EditCardMetrics.width, height: EditCardMetrics.height(text)),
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
